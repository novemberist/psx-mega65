#include "Vcpu_bridge_tb.h"
#include "verilated.h"
#include "sdram.hpp"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <random>
#include <sstream>
#include <stdexcept>
#include <vector>

static uint32_t apply_be32(uint32_t old_v, uint32_t new_v, uint8_t be) {
    uint32_t out = old_v;
    for (int i = 0; i < 4; ++i) {
        if ((be >> i) & 1) {
            uint32_t mask = 0xffU << (8 * i);
            out = (out & ~mask) | (new_v & mask);
        }
    }
    return out;
}

static uint64_t apply_be64(uint64_t old_v, uint64_t new_v, uint8_t be) {
    uint64_t out = old_v;
    for (int i = 0; i < 8; ++i) {
        if ((be >> i) & 1) {
            uint64_t mask = 0xffULL << (8 * i);
            out = (out & ~mask) | (new_v & mask);
        }
    }
    return out;
}

struct DmaFifoItem {
    uint32_t adr;  // byte addr[22:0]
    uint32_t data;
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    bool negative_test = false;
    for (int i = 1; i < argc; ++i) {
        if (std::string(argv[i]) == "--negative") negative_test = true;
    }

    Vcpu_bridge_tb dut;
    Sdram ram(TEST_MHZ);
    // Bank 0 golden memory (16 MiB as 32-bit words = 4M words) matching Sdram 0x6969 init
    std::vector<uint32_t> bank0_ref(1u << 22, 0x69696969U);
    // Bank 1/2/3 VRAM golden memory for concurrent background traffic check
    std::vector<uint64_t> vram_ref(1u << 17, 0x6969696969696969ULL);

    std::deque<DmaFifoItem> dmafifo;
    std::deque<uint64_t> vram_exp_reads;
    bool vram_bg_enable = false;
    int vram_bg_cnt = 0;

    // Reset pins
    dut.clk1x = 0;
    dut.clk3x = 0;
    dut.clk2x = 0;
    dut.clk_sdr = 0;
    dut.rst_psx = 1;
    dut.rst_sdr = 1;
    dut.ram_ena = 0;
    dut.ram_rnw = 1;
    dut.ram_dma = 0;
    dut.ram_cache = 0;
    dut.ram_cntDMA = 0;
    dut.ram_Adr = 0;
    dut.ram_be = 0;
    dut.ram_dataWrite = 0;
    dut.ram_dmafifo_adr = 0;
    dut.ram_dmafifo_data = 0;
    dut.ram_dmafifo_empty = 1;
    dut.loader_active = 1;
    dut.loader_req_valid = 0;
    dut.loader_req_write = 0;
    dut.loader_req_last = 1;
    dut.loader_req_addr = 0;
    dut.loader_req_wdata = 0;
    dut.loader_req_be = 0xff;
    dut.vram_rd = 0;
    dut.vram_we = 0;
    dut.vram_addr = 0;
    dut.vram_burstcnt = 0;
    dut.vram_be = 0;
    dut.vram_din = 0;
    dut.dq_in = 0;
    dut.eval();

    const int64_t half_sdr = 4545; // 110 MHz
    const int64_t half_3x = 4921;  // 101.6064 MHz
    const int64_t half_2x = 7381;  // 67.7376 MHz
    int64_t next_sdr = half_sdr;
    int64_t next_3x = 197;
    int64_t next_2x = 413;
    int clk3x_half_phase = 0; // 0..5 across one clk1x period (rising clk3x at 0,2,4; rising clk1x at 0)
    int64_t vram_checks = 0;
    std::mt19937_64 rng(0xC2012026ULL);

    // Step one event, handling synchronous DMA FIFO, concurrent VRAM traffic, and SDRAM edges
    auto advance_event = [&]() -> std::pair<bool, bool> {
        bool clk1x_rose = false;
        bool clk3x_rose = false;

        if (next_sdr <= next_3x && next_sdr <= next_2x) {
            next_sdr += half_sdr;
            dut.clk_sdr = !dut.clk_sdr;
            if (!dut.clk_sdr) dut.dq_in = ram.dq();
            dut.eval();
            if (dut.clk_sdr) ram.edge(dut);
        } else if (next_3x <= next_2x) {
            next_3x += half_3x;
            bool next_val = ((clk3x_half_phase & 1) == 0);
            bool next_1x  = (clk3x_half_phase < 3) ? 1 : 0;
            clk1x_rose = (clk3x_half_phase == 0);
            clk3x_rose = next_val;
            clk3x_half_phase = (clk3x_half_phase + 1) % 6;

            // Ensure combinational FWFT DMA FIFO outputs reflect current front before clk3x edge
            if (dmafifo.empty()) {
                dut.ram_dmafifo_empty = 1;
                dut.ram_dmafifo_adr = 0;
                dut.ram_dmafifo_data = 0;
            } else {
                dut.ram_dmafifo_empty = 0;
                dut.ram_dmafifo_adr = dmafifo.front().adr;
                dut.ram_dmafifo_data = dmafifo.front().data;
            }
            dut.eval();

            bool do_dma_pop = (next_val && !dut.rst_psx && dut.ram_dmafifo_read && !dmafifo.empty());
            dut.clk3x = next_val;
            dut.clk1x = next_1x;
            dut.eval();

            if (do_dma_pop) {
                dmafifo.pop_front();
                if (dmafifo.empty()) {
                    dut.ram_dmafifo_empty = 1;
                    dut.ram_dmafifo_adr = 0;
                    dut.ram_dmafifo_data = 0;
                } else {
                    dut.ram_dmafifo_empty = 0;
                    dut.ram_dmafifo_adr = dmafifo.front().adr;
                    dut.ram_dmafifo_data = dmafifo.front().data;
                }
                dut.eval();
            }
        } else {
            next_2x += half_2x;
            dut.clk2x = !dut.clk2x;
            dut.eval();
            if (dut.clk2x && !dut.rst_psx) {
                if (dut.vram_dout_ready) {
                    if (vram_exp_reads.empty()) throw std::runtime_error("Unexpected vram_dout_ready");
                    uint64_t exp = vram_exp_reads.front();
                    vram_exp_reads.pop_front();
                    if (dut.vram_dout != exp) throw std::runtime_error("VRAM background data mismatch");
                    ++vram_checks;
                }
                if ((dut.vram_we || dut.vram_rd) && !dut.vram_busy) {
                    uint32_t waddr = (dut.vram_addr >> 3) & 0x1ffffU;
                    if (dut.vram_we) {
                        vram_ref[waddr] = apply_be64(vram_ref[waddr], dut.vram_din, dut.vram_be);
                    } else {
                        for (int b = 0; b < dut.vram_burstcnt; ++b) {
                            vram_exp_reads.push_back(vram_ref[(waddr + b) & 0x1ffffU]);
                        }
                    }
                    dut.vram_we = 0;
                    dut.vram_rd = 0;
                }
                if (vram_bg_enable && !dut.vram_busy && !dut.vram_we && !dut.vram_rd && vram_exp_reads.size() < 24) {
                    ++vram_bg_cnt;
                    uint32_t addr64 = static_cast<uint32_t>(rng() & 0x1ffffU);
                    if ((vram_bg_cnt % 4) != 0) {
                        dut.vram_we = 1;
                        dut.vram_addr = addr64 << 3;
                        dut.vram_burstcnt = 1;
                        dut.vram_be = 0xff;
                        dut.vram_din = rng();
                    } else {
                        dut.vram_rd = 1;
                        dut.vram_addr = (addr64 & 0x1fff8U) << 3;
                        dut.vram_burstcnt = 4;
                    }
                }
                dut.eval();
            }
        }
        return {clk1x_rose, clk3x_rose};
    };

    auto step_sdr_cycles = [&](int n) {
        int seen = 0;
        while (seen < n) {
            int64_t prev_next_sdr = next_sdr;
            advance_event();
            if (next_sdr != prev_next_sdr && dut.clk_sdr) ++seen;
        }
    };

    // Release reset & wait for SDRAM init
    step_sdr_cycles(40);
    dut.rst_sdr = 0;
    for (int i = 0; i < 40000 && !dut.initialized; ++i) step_sdr_cycles(1);
    if (!dut.initialized) throw std::runtime_error("SDRAM failed to initialize");

    // -------------------------------------------------------------------------
    // Case 1: Reset-time Loader BIOS preload & readback (slots 0 & 1)
    // -------------------------------------------------------------------------
    auto loader_write64 = [&](uint32_t byte_addr, uint64_t val, uint8_t be) {
        dut.loader_req_valid = 1;
        dut.loader_req_write = 1;
        dut.loader_req_last = 1;
        dut.loader_req_addr = (byte_addr >> 3) & 0x1fffffU;
        dut.loader_req_wdata = val;
        dut.loader_req_be = be;
        dut.eval();
        int guard = 0;
        while (true) {
            step_sdr_cycles(1);
            if (dut.loader_req_ready) break;
            if (++guard > 5000) throw std::runtime_error("loader write ready timeout");
        }
        dut.loader_req_valid = 0;
        guard = 0;
        while (!dut.loader_wr_done) {
            step_sdr_cycles(1);
            if (++guard > 500) throw std::runtime_error("loader wr_done timeout");
        }
        uint32_t widx = (byte_addr & 0xffffffU) >> 2;
        bank0_ref[widx] = apply_be32(bank0_ref[widx], static_cast<uint32_t>(val), be & 0xf);
        bank0_ref[widx + 1] = apply_be32(bank0_ref[widx + 1], static_cast<uint32_t>(val >> 32), (be >> 4) & 0xf);
    };

    auto loader_read64 = [&](uint32_t byte_addr) -> uint64_t {
        dut.loader_req_valid = 1;
        dut.loader_req_write = 0;
        dut.loader_req_last = 1;
        dut.loader_req_addr = (byte_addr >> 3) & 0x1fffffU;
        dut.loader_req_be = 0xff;
        dut.eval();
        int guard = 0;
        while (true) {
            step_sdr_cycles(1);
            if (dut.loader_req_ready) break;
            if (++guard > 5000) throw std::runtime_error("loader read ready timeout");
        }
        dut.loader_req_valid = 0;
        guard = 0;
        while (!dut.loader_rsp_valid) {
            step_sdr_cycles(1);
            if (++guard > 5000) throw std::runtime_error("loader rsp_valid timeout");
        }
        return dut.loader_rsp_data;
    };

    // Preload 4 KiB BIOS slot 0 (0x800000..0x800FF8) + slot 1 spot words (0x880000..0x880038)
    for (uint32_t off = 0; off < 4096; off += 8) {
        loader_write64(0x800000U + off, rng(), 0xff);
    }
    for (uint32_t off = 0; off < 64; off += 8) {
        loader_write64(0x880000U + off, rng(), 0xff);
    }
    for (uint32_t off = 0; off < 4096; off += 8) {
        uint64_t got = loader_read64(0x800000U + off);
        uint32_t widx = (0x800000U + off) >> 2;
        uint64_t exp = static_cast<uint64_t>(bank0_ref[widx]) | (static_cast<uint64_t>(bank0_ref[widx + 1]) << 32);
        if (got != exp) throw std::runtime_error("Loader BIOS readback mismatch");
    }

    // Helper: step 1 clk1x rising edge
    auto step_1x = [&]() {
        while (!advance_event().first) {}
    };

    // Release PSX side into active mode and enable concurrent VRAM background traffic!
    dut.loader_active = 0;
    dut.rst_psx = 0;
    vram_bg_enable = true;
    step_sdr_cycles(50);
    step_1x();

    // Wait for a CPU uncached/write transaction on clk1x
    auto cpu_tx = [&](bool is_read, bool is_cache, uint32_t psx_ram_adr25, uint8_t be, uint32_t wdata) {
        dut.ram_ena = 1;
        dut.ram_rnw = is_read ? 1 : 0;
        dut.ram_dma = 0;
        dut.ram_cache = is_cache ? 1 : 0;
        dut.ram_cntDMA = 0;
        dut.ram_Adr = psx_ram_adr25;
        dut.ram_be = be;
        dut.ram_dataWrite = wdata;
        dut.eval();
        step_1x();
        dut.ram_ena = 0;
        dut.eval();

        uint32_t cache_words[4] = {0, 0, 0, 0};
        uint8_t seen_cache_mask = 0;
        int guard = 0;
        bool got_done = false;
        uint32_t read32 = 0;

        while (!got_done) {
            auto ev = advance_event();
            if (ev.second && dut.cache_wr != 0) {
                uint8_t m = dut.cache_wr;
                if ((m & (m - 1)) != 0) throw std::runtime_error("Non-onehot cache_wr");
                int idx = __builtin_ctz(m);
                if (dut.cache_addr != ((psx_ram_adr25 >> 4) & 0xffU)) {
                    throw std::runtime_error("cache_addr mismatch");
                }
                cache_words[idx] = dut.cache_data;
                seen_cache_mask |= m;
            }
            if (ev.first && dut.ram_done) {
                got_done = true;
                read32 = dut.ram_dataRead32;
            }
            if (++guard > 200000) throw std::runtime_error("cpu_tx timeout");
        }

        uint32_t phys_w = ((psx_ram_adr25 & (1U << 23)) ? (0x800000U >> 2) : 0U) | ((psx_ram_adr25 & 0x1fffffU) >> 2);
        if (!is_read) {
            bank0_ref[phys_w] = apply_be32(bank0_ref[phys_w], wdata, be);
        } else if (!is_cache) {
            uint32_t exp = bank0_ref[phys_w];
            if (negative_test) exp ^= 1U;
            if (read32 != exp) {
                std::ostringstream oss;
                oss << "CPU32 read mismatch @adr=0x" << std::hex << psx_ram_adr25
                    << " exp=0x" << exp << " got=0x" << read32
                    << " ref[+1]=0x" << bank0_ref[phys_w + 1]
                    << " ref[+2]=0x" << bank0_ref[phys_w + 2]
                    << " ref[+3]=0x" << bank0_ref[phys_w + 3];
                throw std::runtime_error(oss.str());
            }
        } else {
            uint32_t w0 = (psx_ram_adr25 >> 2) & 3U;
            bool is_bios_icache = (psx_ram_adr25 & (1U << 23)) != 0;
            uint8_t exp_mask = is_bios_icache
                ? static_cast<uint8_t>(1U << w0)
                : static_cast<uint8_t>(0xfU & ~((1U << w0) - 1U));
            if (seen_cache_mask != exp_mask) {
                std::ostringstream oss;
                oss << "I-cache mask mismatch w0=" << w0 << " exp=" << int(exp_mask) << " got=" << int(seen_cache_mask);
                throw std::runtime_error(oss.str());
            }
            uint32_t base_w = phys_w & ~3U;
            uint32_t k_end = is_bios_icache ? (w0 + 1U) : 4U;
            for (uint32_t k = w0; k < k_end; ++k) {
                if (cache_words[k] != bank0_ref[base_w + k]) {
                    throw std::runtime_error("I-cache fill word mismatch");
                }
            }
            if (read32 != bank0_ref[base_w + w0]) {
                throw std::runtime_error("I-cache ram_dataRead32 first-word mismatch");
            }
        }
    };

    // Check BIOS reads via psx_ram_Adr[24:23]=2'b01 (slot 0 + slot 1)
    for (uint32_t off = 0; off < 256; off += 4) {
        cpu_tx(true, false, (1U << 23) | off, 0, 0);
    }
    for (uint32_t off = 0; off < 64; off += 4) {
        cpu_tx(true, false, (1U << 23) | (1U << 19) | off, 0, 0);
    }

    // Case 2: All 15 non-zero byte-enable masks on both even/odd 32-bit halves + RaW check
    for (int half = 0; half < 2; ++half) {
        for (uint8_t be = 1; be < 16; ++be) {
            uint32_t adr = (0x1000U + static_cast<uint32_t>(be) * 16U) + (half * 4U);
            cpu_tx(false, false, adr, 0xf, static_cast<uint32_t>(rng()));
            cpu_tx(false, false, adr, be, static_cast<uint32_t>(rng()));
            cpu_tx(true, false, adr, 0, 0);
        }
    }

    // Case 3: I-cache fills across all w0 = 0, 1, 2, 3 offsets (both Main RAM and BIOS!)
    for (uint32_t off = 0; off < 64; off += 4) {
        cpu_tx(false, false, 0x2000U + off, 0xf, static_cast<uint32_t>(rng()));
    }
    for (uint32_t w0 = 0; w0 < 4; ++w0) {
        cpu_tx(true, true, 0x2000U + 16U + w0 * 4U, 0, 0); // Main RAM line
        cpu_tx(true, true, (1U << 23) + 0x100U + w0 * 4U, 0, 0); // BIOS line
    }

    auto push_dmafifo = [&](uint32_t adr, uint32_t data) {
        dmafifo.push_back({adr, data});
        bank0_ref[(adr & 0x1fffffU) >> 2] = data;
    };

    // Case 4: DMA Write FIFO (ram_dmafifo) burst -> immediate CPU read AND DMA read RaW
    for (uint32_t i = 0; i < 16; ++i) {
        push_dmafifo(0x3004U + i * 4U, static_cast<uint32_t>(rng()));
    }
    // Immediately issue a CPU read of the last DMA-written word BEFORE dmafifo even drains!
    cpu_tx(true, false, 0x3004U + 15U * 4U, 0, 0);
    if (!dmafifo.empty()) throw std::runtime_error("dmafifo did not drain before CPU read");

    // Case 5: DMA Read Bursts (1..4 words at both even/odd 32b alignment + pipelined autoread + READHEADER)
    auto dma_burst_test = [&](const std::vector<std::pair<uint32_t, uint8_t>>& bursts) {
        std::deque<uint32_t> exp_dma_words;
        std::deque<uint32_t> exp_burst_lens;
        uint32_t cur_burst_rem = 0;
        size_t req_idx = 0;
        size_t acks_seen = 0;
        bool issue_next_on_this_cycle = true;
        int guard = 0;

        while (req_idx < bursts.size() || !exp_dma_words.empty() || acks_seen < bursts.size()) {
            if (issue_next_on_this_cycle && req_idx < bursts.size()) {
                dut.ram_ena = 1;
                dut.ram_rnw = 1;
                dut.ram_dma = 1;
                dut.ram_cache = 0;
                dut.ram_Adr = bursts[req_idx].first;
                dut.ram_cntDMA = bursts[req_idx].second;
                uint32_t nwords = bursts[req_idx].second + 1U;
                exp_burst_lens.push_back(nwords);
                uint32_t wbase = (bursts[req_idx].first & 0x1fffffU) >> 2;
                for (uint32_t k = 0; k < nwords; ++k) {
                    exp_dma_words.push_back(bank0_ref[wbase + k]);
                }
                ++req_idx;
                issue_next_on_this_cycle = false;
            } else {
                dut.ram_ena = 0;
            }
            dut.eval();
            step_1x();
            if (dut.dma_reqprocessed) {
                ++acks_seen;
                // Trigger pipelined back-to-back autoread request immediately on next clk1x!
                if (req_idx < bursts.size()) issue_next_on_this_cycle = true;
            }
            if (cur_burst_rem > 0 && !dut.dma_wr) {
                throw std::runtime_error("Non-atomic gap inside DMA read burst (dma_wr dropped mid-burst)");
            }
            if (dut.dma_wr) {
                if (acks_seen == 0) {
                    throw std::runtime_error("dma_wr arrived before dma_reqprocessed");
                }
                if (exp_dma_words.empty()) throw std::runtime_error("Unexpected dma_wr");
                if (cur_burst_rem == 0) {
                    if (exp_burst_lens.empty()) throw std::runtime_error("Missing expected DMA burst length");
                    cur_burst_rem = exp_burst_lens.front();
                    exp_burst_lens.pop_front();
                }
                --cur_burst_rem;
                uint32_t exp = exp_dma_words.front();
                exp_dma_words.pop_front();
                if (dut.dma_data != exp) {
                    std::ostringstream oss;
                    oss << "DMA read mismatch exp=0x" << std::hex << exp << " got=0x" << dut.dma_data;
                    throw std::runtime_error(oss.str());
                }
            }
            if (++guard > 200000) throw std::runtime_error("dma_burst_test timeout");
        }
        if (cur_burst_rem != 0 || !exp_burst_lens.empty()) {
            throw std::runtime_error("Incomplete DMA burst tracking at end of dma_burst_test");
        }
        dut.ram_ena = 0;
        dut.ram_dma = 0;
        dut.eval();
    };

    // Write known data for DMA read bursts + test 1..4 words at even/odd alignment + pipelined autoread
    for (uint32_t off = 0; off < 64; off += 4) {
        push_dmafifo(0x4000U + off, static_cast<uint32_t>(rng()));
    }
    for (uint8_t cnt = 0; cnt < 4; ++cnt) {
        dma_burst_test({{0x4000U, cnt}}); // even
        dma_burst_test({{0x4004U, cnt}}); // odd (covers 3-beat 64b span at cnt=3)
    }
    // Single-word READHEADER + pipelined 4-word autoread chain
    dma_burst_test({
        {0x4000U, 0},
        {0x4004U, 3},
        {0x4014U, 3},
        {0x4024U, 2},
        {0x4030U, 3},
    });

    // Stress batch: 64 mixed odd/even 1..4-word DMA bursts under heavy VRAM + refresh contention
    vram_bg_enable = true;
    std::vector<std::pair<uint32_t, uint8_t>> stress_bursts;
    for (int i = 0; i < 64; ++i) {
        if ((i % 4) == 0) {
            stress_bursts.push_back({0x4004U, 3}); // 3-beat odd-aligned 4-word burst
        } else if ((i % 4) == 1) {
            stress_bursts.push_back({0x4000U, 0}); // 1-word OT header read
        } else {
            uint32_t addr = 0x4000U + static_cast<uint32_t>((i & 7) * 4);
            uint8_t cnt = static_cast<uint8_t>(i & 3);
            stress_bursts.push_back({addr, cnt});
        }
    }
    dma_burst_test(stress_bursts);

    // Case 6: DMA write combining. Random runs (ascending, descending, repeated address, odd starts) with
    // random producer gaps; an immediately following CPU read of the last word must see it (strict RaW).
    for (int run = 0; run < 400; ++run) {
        uint32_t base = 0x6000U + (static_cast<uint32_t>(rng() & 0xffU) << 2);
        int len = 1 + static_cast<int>(rng() % 12);
        int dir = static_cast<int>(rng() % 3) - 1; // -1, 0, +1 word per step
        uint32_t adr = base;
        for (int i = 0; i < len; ++i) {
            push_dmafifo(adr, static_cast<uint32_t>(rng()));
            int gap = ((rng() & 3U) == 0) ? static_cast<int>(rng() % 6) : 0;
            for (int g = 0; g < gap; ++g) step_1x();
            if (i + 1 < len) adr = static_cast<uint32_t>(static_cast<int64_t>(adr) + 4 * dir);
        }
        if ((run & 1) == 0) cpu_tx(true, false, adr, 0, 0);
        else                dma_burst_test({{adr & ~0xfU, 3}});
    }
    for (uint32_t off = 0; off < 0x400U; off += 4) cpu_tx(true, false, 0x6000U + off, 0, 0);

    // Case 7: throughput floor without VRAM traffic, so a lost optimisation is noticed.
    vram_bg_enable = false;
    for (int i = 0; i < 400; ++i) step_1x();
    auto wait_idle = [&]() {
        int n = 0;
        while (!dut.bridge_idle) {
            step_1x();
            if (++n > 20000) throw std::runtime_error("bridge_idle timeout");
        }
        return n;
    };
    wait_idle();
    int dma_wr_clks = 0;
    for (uint32_t i = 0; i < 512; ++i) {
        push_dmafifo(0x8000U + i * 4U, static_cast<uint32_t>(rng()));
        step_1x();
        ++dma_wr_clks;
    }
    dma_wr_clks += wait_idle();
    int64_t t0 = next_3x;
    std::vector<std::pair<uint32_t, uint8_t>> seq_bursts;
    for (uint32_t i = 0; i < 128; ++i) seq_bursts.push_back({0x8000U + i * 16U, 3});
    dma_burst_test(seq_bursts);
    int dma_rd_clks = static_cast<int>((next_3x - t0) / (6 * half_3x));
    std::printf("THROUGHPUT dma_write=%d clk1x/512w dma_read=%d clk1x/512w\n", dma_wr_clks, dma_rd_clks);
    if (dma_wr_clks > 560) throw std::runtime_error("DMA write throughput below 0.91 word/clk1x");
    if (dma_rd_clks > 640) throw std::runtime_error("DMA read throughput below 0.80 word/clk1x");
    vram_bg_enable = true;

    // Drain everything cleanly
    vram_bg_enable = false;
    int drain_guard = 0;
    while (!(dut.bridge_idle && dut.vram_drained && vram_exp_reads.empty())) {
        step_1x();
        if (++drain_guard > 200000) throw std::runtime_error("drain timeout");
    }

    std::printf("PASS cpu_bridge_tb mhz=%d bank_mode=%d vram_checks=%lld idle=%d\n",
                TEST_MHZ, BANK_MODE, static_cast<long long>(vram_checks), int(dut.bridge_idle));
    return 0;
}
