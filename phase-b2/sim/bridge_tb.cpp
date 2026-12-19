#include "Vbridge_tb.h"
#include "verilated.h"
#include "sdram.hpp"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <random>
#include <vector>

static uint64_t apply_be(uint64_t old_val, uint64_t new_val, uint8_t be) {
    uint64_t out = old_val;
    for (int i = 0; i < 8; ++i) {
        if ((be >> i) & 1) {
            uint64_t mask = 0xffULL << (8 * i);
            out = (out & ~mask) | (new_val & mask);
        }
    }
    return out;
}

struct PendingReq {
    bool is_write;
    uint32_t word_addr; // 17-bit 64b word index
    uint8_t burst;
    uint8_t be;
    uint64_t wdata;
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    bool negative_test = false;
    for (int i = 1; i < argc; ++i) {
        if (std::string(argv[i]) == "--negative") negative_test = true;
    }

    Vbridge_tb dut;
    Sdram ram(TEST_MHZ);
    std::vector<uint64_t> shadow(1u << 17, 0x6969696969696969ULL);
    std::deque<uint64_t> expected_reads;
    std::deque<PendingReq> cmd_queue;

    dut.clk2x = 0;
    dut.clk_sdr = 0;
    dut.rst2x = 1;
    dut.rst_sdr = 1;
    dut.vram_rd = 0;
    dut.vram_we = 0;
    dut.vram_addr = 0;
    dut.vram_burstcnt = 0;
    dut.vram_be = 0;
    dut.vram_din = 0;
    dut.cpu_preload_start = 0;
    dut.cpu_enable = 0;
    dut.cpu_rate_mode = 0;
    dut.dq_in = 0;
    dut.eval();

    const int64_t half_sdr = (TEST_MHZ == 110) ? 4545 : 5000; // ps
    const int64_t half_2x = 7381; // ~67.7376 MHz
    int64_t now = 0;
    int64_t next_sdr = half_sdr;
    int64_t next_2x = 317; // deliberate phase offset
    int64_t sdr_edges = 0;
    int64_t vram_reads_checked = 0;
    int64_t vram_writes_issued = 0;

    bool active_valid = false;
    PendingReq active_req{};

    auto step_until_2x = [&](const char* label, int max_2x_cycles, auto&& pred) {
        int count = 0;
        while (!pred()) {
            if (count > max_2x_cycles) {
                std::ostringstream oss;
                oss << "Timeout in " << label
                    << " init=" << int(dut.initialized)
                    << " preload=" << int(dut.cpu_preload_done)
                    << " drained=" << int(dut.bridge_drained)
                    << " busy=" << int(dut.vram_busy)
                    << " active=" << int(active_valid)
                    << " cmdq=" << cmd_queue.size()
                    << " exp_rd=" << expected_reads.size()
                    << " wr_issued=" << vram_writes_issued
                    << " rd_checked=" << vram_reads_checked;
                throw std::runtime_error(oss.str());
            }
            if (next_sdr <= next_2x) {
                now = next_sdr;
                next_sdr += half_sdr;
                dut.clk_sdr = !dut.clk_sdr;
                if (!dut.clk_sdr) {
                    dut.dq_in = ram.dq();
                }
                dut.eval();
                if (dut.clk_sdr) {
                    ram.edge(dut);
                    ++sdr_edges;
                }
            } else {
                now = next_2x;
                next_2x += half_2x;
                dut.clk2x = !dut.clk2x;
                dut.eval();
                if (dut.clk2x) {
                    ++count;
                    if (dut.vram_dout_ready) {
                        if (expected_reads.empty()) {
                            throw std::runtime_error("Unexpected vram_dout_ready");
                        }
                        uint64_t exp = expected_reads.front();
                        expected_reads.pop_front();
                        if (dut.vram_dout != exp) {
                            std::ostringstream oss;
                            oss << "VRAM read mismatch at beat " << vram_reads_checked
                                << ": expected 0x" << std::hex << exp
                                << ", got 0x" << dut.vram_dout;
                            throw std::runtime_error(oss.str());
                        }
                        ++vram_reads_checked;
                    }
                    if (!dut.rst2x) {
                        if (active_valid && !dut.vram_busy) {
                            // Accepted on this edge
                            if (active_req.is_write) {
                                uint32_t w = active_req.word_addr & 0x1ffff;
                                shadow[w] = apply_be(shadow[w], active_req.wdata, active_req.be);
                                ++vram_writes_issued;
                            } else {
                                for (int b = 0; b < active_req.burst; ++b) {
                                    uint32_t w = (active_req.word_addr + b) & 0x1ffff;
                                    uint64_t val = shadow[w];
                                    if (negative_test && vram_reads_checked == 10 && b == 0) {
                                        val ^= 1ULL;
                                    }
                                    expected_reads.push_back(val);
                                }
                            }
                            active_valid = false;
                        }
                        if (!active_valid && !cmd_queue.empty()) {
                            active_req = cmd_queue.front();
                            cmd_queue.pop_front();
                            active_valid = true;
                        }
                        if (active_valid) {
                            dut.vram_we = active_req.is_write ? 1 : 0;
                            dut.vram_rd = active_req.is_write ? 0 : 1;
                            dut.vram_addr = (active_req.word_addr & 0x1ffff) << 3;
                            dut.vram_burstcnt = active_req.is_write ? 1 : active_req.burst;
                            dut.vram_be = active_req.be;
                            dut.vram_din = active_req.wdata;
                        } else {
                            dut.vram_we = 0;
                            dut.vram_rd = 0;
                            dut.vram_addr = 0;
                            dut.vram_burstcnt = 0;
                            dut.vram_be = 0;
                            dut.vram_din = 0;
                        }
                    }
                    if (dut.cpu_data_error) {
                        throw std::runtime_error("CPU Bank 0 readback data error");
                    }
                    if (dut.cpu_overflow) {
                        throw std::runtime_error("CPU debt overflow");
                    }
                }
            }
        }
    };

    // Reset deassert cleanly
    int reset_wait = 0;
    while (reset_wait < 40) {
        if (next_sdr <= next_2x) {
            now = next_sdr;
            next_sdr += half_sdr;
            dut.clk_sdr = !dut.clk_sdr;
            if (!dut.clk_sdr) {
                dut.dq_in = ram.dq();
            }
            dut.eval();
            if (dut.clk_sdr) {
                ram.edge(dut);
                ++sdr_edges;
            }
        } else {
            now = next_2x;
            next_2x += half_2x;
            dut.clk2x = !dut.clk2x;
            dut.eval();
            if (dut.clk2x) ++reset_wait;
        }
    }
    dut.rst2x = 0;
    dut.rst_sdr = 0;
    dut.cpu_preload_start = 1;

    // Wait for SDRAM init + CPU Bank 0 preload
    step_until_2x("init_preload", 200000, [&]() { return dut.initialized && dut.cpu_preload_done; });
    dut.cpu_preload_start = 0;

    // 1. All 256 byte masks + immediate RaW coherency across lines
    std::mt19937_64 rng(0xB2012026ULL);
    for (int m = 0; m < 256; ++m) {
        uint32_t waddr = ((m * 257) & 0x1ffff);
        uint64_t val = rng();
        // Initialize word first, then test partial byte enable, then immediate RaW read
        cmd_queue.push_back({true, waddr, 1, 0xff, rng()});
        cmd_queue.push_back({true, waddr, 1, static_cast<uint8_t>(m), val});
        cmd_queue.push_back({false, waddr, 1, 0, 0});
    }
    step_until_2x("masks_raw", 200000, [&]() {
        return !active_valid && cmd_queue.empty() && expected_reads.empty() && dut.bridge_drained;
    });

    // 2. Burst-length sweep across row boundaries and line wraps
    const int bursts[] = {1, 2, 3, 7, 16, 64, 80, 112, 128};
    for (int b : bursts) {
        uint32_t base = ((b * 131) & 0x1ff80); // crosses lines/rows
        for (int i = 0; i < b; ++i) {
            cmd_queue.push_back({true, (base + i) & 0x1ffff, 1, 0xff, rng()});
        }
        cmd_queue.push_back({false, base, static_cast<uint8_t>(b), 0, 0});
    }
    step_until_2x("bursts", 200000, [&]() {
        return !active_valid && cmd_queue.empty() && expected_reads.empty() && dut.bridge_drained;
    });

    // 3. Concurrent 48 MB/s CPU Bank 0 load + 1000 randomized mixed VRAM writes & bursts
    dut.cpu_rate_mode = 2; // 48 MB/s
    dut.cpu_enable = 1;
    uint64_t cpu_start_bytes = dut.cpu_bytes_done;
    int64_t cpu_start_sdr = sdr_edges;

    const int mixed_bursts[] = {1, 1, 1, 4, 8, 16, 64, 80};
    for (int step = 0; step < 1000; ++step) {
        if ((step % 4) != 3) {
            uint32_t waddr = static_cast<uint32_t>(rng() & 0x1ffff);
            uint8_t be = static_cast<uint8_t>(rng() & 0xff);
            if (be == 0) be = 0xff;
            cmd_queue.push_back({true, waddr, 1, be, rng()});
        } else {
            uint32_t raddr = static_cast<uint32_t>(rng() & 0x1ffff);
            int bl = mixed_bursts[step % 8];
            cmd_queue.push_back({false, raddr, static_cast<uint8_t>(bl), 0, 0});
        }
        if (cmd_queue.size() >= 64) {
            step_until_2x("mixed_pace", 100000, [&]() { return cmd_queue.size() < 16; });
        }
    }
    step_until_2x("mixed_drain", 500000, [&]() {
        return !active_valid && cmd_queue.empty() && expected_reads.empty() && dut.bridge_drained;
    });

    double elapsed_ms = static_cast<double>(sdr_edges - cpu_start_sdr) / (TEST_MHZ * 1000.0);
    double cpu_mb_s = static_cast<double>(dut.cpu_bytes_done - cpu_start_bytes) / (elapsed_ms * 1000.0);
    dut.cpu_enable = 0;
    step_until_2x("cpu_drain", 5000, [&]() { return dut.cpu_debt == 0; });

    if (cpu_mb_s < 47.0) {
        std::cerr << "CPU throughput below target: " << cpu_mb_s << " MB/s\n";
        return 1;
    }

    std::printf("PASS bridge_tb mhz=%d bank_mode=%d writes=%lld reads=%lld cpu_MB_s=%.3f elapsed_ms=%.3f\n",
                TEST_MHZ, BANK_MODE,
                static_cast<long long>(vram_writes_issued),
                static_cast<long long>(vram_reads_checked),
                cpu_mb_s, elapsed_ms);
    return 0;
}
