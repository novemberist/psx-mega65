#include "Vd2_cd_ring_tb.h"
#include "verilated.h"

#include <cmath>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>

static uint16_t word_pattern(uint32_t gen, uint32_t lba, uint32_t idx) {
    uint32_t v = (gen * 0x45D9F3Bu) ^ (lba * 0x9E3779B1u) ^ (idx * 0x85EBCA6Bu);
    return static_cast<uint16_t>((v ^ (v >> 16)) & 0xFFFFu);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    bool negative = false;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--negative") == 0) negative = true;
    }

    Vd2_cd_ring_tb* dut = new Vd2_cd_ring_tb;
    dut->dma_clk = 0;
    dut->dma_rst = 1;
    dut->dma_wr_en = 0;
    dut->host_commit_req = 0;
    dut->host_toc_req = 0;
    dut->clk1x = 0;
    dut->rst_1x = 1;
    dut->cd_hps_req = 0;
    dut->cd_hps_lba = 0;
    dut->eval();

    // Dual-clock integer step on 200 MHz grid: dma_clk = 100 MHz, clk1x = 33.8688 MHz
    uint64_t acc_1x = 0;
    const uint64_t step_1x = static_cast<uint64_t>(std::llround((33868800.0 * 2.0 / 200000000.0) * (double)(1ULL << 32)));
    uint64_t ticks = 0;

    std::vector<uint32_t> toc_seen(400, 0xFFFFFFFFu);
    uint32_t toc_count = 0;

    auto step_tick = [&](bool check_toc = true) {
        dut->dma_clk ^= 1;
        bool dma_rise = (dut->dma_clk == 1);
        acc_1x += step_1x;
        bool clk1x_rise = false;
        if (acc_1x >= (1ULL << 32)) {
            acc_1x -= (1ULL << 32);
            dut->clk1x ^= 1;
            clk1x_rise = (dut->clk1x == 1);
        }
        dut->eval();
        ++ticks;
        if (check_toc && clk1x_rise && !dut->rst_1x && dut->trackinfo_write) {
            if (dut->trackinfo_addr < 400) {
                toc_seen[dut->trackinfo_addr] = dut->trackinfo_data;
                ++toc_count;
            }
        }
        return std::make_pair(dma_rise, clk1x_rise);
    };

    // Reset
    for (int i = 0; i < 40; ++i) step_tick(false);
    dut->dma_rst = 0;
    dut->rst_1x = 0;
    for (int i = 0; i < 20; ++i) step_tick(false);

    // 1. Transfer 400 TOC words across CDC
    for (uint32_t a = 0; a < 400; ++a) {
        uint32_t expected_word = (a * 0x01010101u) ^ 0xA5A55A5Au;
        while (dut->host_toc_busy) step_tick();
        dut->host_toc_addr = a;
        dut->host_toc_data = expected_word;
        dut->host_toc_req  = 1;
        while (true) {
            auto [d, c] = step_tick();
            if (d) { dut->host_toc_req = 0; break; }
        }
        while (dut->host_toc_busy) step_tick();
    }
    for (int i = 0; i < 30; ++i) step_tick();
    if (toc_count != 400) {
        std::cerr << "TOC count mismatch: " << toc_count << "\n";
        return 1;
    }
    for (uint32_t a = 0; a < 400; ++a) {
        uint32_t expected_word = (a * 0x01010101u) ^ 0xA5A55A5Au;
        if (toc_seen[a] != expected_word) {
            std::cerr << "TOC data mismatch at " << a << "\n";
            return 1;
        }
    }

    auto host_write_slot = [&](uint32_t slot, uint32_t gen, uint32_t lba, bool flip_err = false) {
        for (uint32_t w = 0; w < 1176; ++w) {
            while (true) {
                auto [d, c] = step_tick();
                if (!d) {
                    dut->dma_wr_en   = 1;
                    dut->dma_wr_slot = slot;
                    dut->dma_wr_idx  = w;
                    uint16_t val = word_pattern(gen, lba, w);
                    if (flip_err && w == 777) val ^= 0x0040u;
                    dut->dma_wr_data = val;
                    break;
                }
            }
            while (true) {
                auto [d, c] = step_tick();
                if (d) break;
            }
        }
        while (true) {
            auto [d, c] = step_tick();
            if (!d) { dut->dma_wr_en = 0; break; }
        }
        while (dut->host_commit_busy) step_tick();
        while (true) {
            auto [d, c] = step_tick();
            if (!d) {
                dut->host_commit_req        = 1;
                dut->host_commit_slot       = slot;
                dut->host_commit_lba        = lba;
                dut->host_commit_gen        = gen;
                dut->host_commit_invalidate = 0;
                break;
            }
        }
        while (true) {
            auto [d, c] = step_tick();
            if (d) { dut->host_commit_req = 0; break; }
        }
        while (dut->host_commit_busy) step_tick();
    };

    auto host_invalidate = [&](uint32_t new_gen) {
        while (dut->host_commit_busy) step_tick();
        while (true) {
            auto [d, c] = step_tick();
            if (!d) {
                dut->host_commit_req        = 1;
                dut->host_commit_slot       = 0;
                dut->host_commit_lba        = 0;
                dut->host_commit_gen        = new_gen;
                dut->host_commit_invalidate = 1;
                break;
            }
        }
        while (true) {
            auto [d, c] = step_tick();
            if (d) { dut->host_commit_req = 0; break; }
        }
        while (dut->host_commit_busy) step_tick();
    };

    auto core_read_sector = [&](uint32_t gen, uint32_t lba, bool expect_miss_first, bool refill_on_miss, uint32_t refill_slot) {
        // Drive cd_hps_req = 1 on clk1x
        while (true) {
            auto [d, c] = step_tick();
            if (!c && dut->clk1x == 0) {
                dut->cd_hps_req = 1;
                dut->cd_hps_lba = lba;
                break;
            }
        }
        bool saw_miss = false;
        bool ack_seen = false;
        uint32_t words_got = 0;
        uint32_t guard = 0;
        while (words_got < 1176) {
            auto [d, c] = step_tick();
            if (++guard > 200000) {
                std::cerr << "Timeout reading lba=" << lba << "\n";
                std::exit(1);
            }
            if (d && dut->host_miss_valid && !saw_miss) {
                saw_miss = true;
                if (dut->host_miss_lba != lba) {
                    std::cerr << "Miss LBA mismatch: got=" << dut->host_miss_lba << " exp=" << lba << "\n";
                    std::exit(1);
                }
                if (refill_on_miss) {
                    host_write_slot(refill_slot, gen, lba, false);
                }
            }
            if (c) {
                if (dut->cd_hps_ack && !ack_seen) {
                    ack_seen = true;
                    dut->cd_hps_req = 0; // Mirrors cd_top.vhd SFETCH_HPSACK clearing req
                }
                if (dut->cd_hps_write) {
                    uint16_t exp = word_pattern(gen, lba, words_got);
                    if (dut->cd_hps_data != exp) {
                        std::cerr << "Word mismatch lba=" << lba << " idx=" << words_got
                                  << " got=0x" << std::hex << dut->cd_hps_data
                                  << " exp=0x" << exp << std::dec << "\n";
                        std::exit(1);
                    }
                    ++words_got;
                }
            }
        }
        if (expect_miss_first && !saw_miss) {
            std::cerr << "Expected miss for lba=" << lba << " but hit unexpectedly!\n";
            std::exit(1);
        }
        if (!expect_miss_first && saw_miss) {
            std::cerr << "Unexpected miss for preloaded lba=" << lba << "!\n";
            std::exit(1);
        }
        // Wait for consume_pulse
        bool saw_consume = false;
        for (int i = 0; i < 60 && !saw_consume; ++i) {
            auto [d, c] = step_tick();
            if (d && dut->host_consume_pulse) saw_consume = true;
        }
        if (!saw_consume || dut->host_last_lba != lba) {
            std::cerr << "Missing consume update for lba=" << lba << "\n";
            std::exit(1);
        }
    };

    // 2. Select disc generation 1 and preload slots 0..31 with LBAs 150..181
    host_invalidate(1);
    uint32_t next_fill_lba = 150;
    for (uint32_t s = 0; s < 32; ++s) {
        host_write_slot(s, 1, next_fill_lba, negative && (next_fill_lba == 166));
        ++next_fill_lba;
    }

    // 3. Stream 48 sequential sectors (150..197), rotating ring slots once consumed
    for (uint32_t i = 0; i < 48; ++i) {
        uint32_t lba = 150 + i;
        core_read_sector(1, lba, false, false, 0);
        if (next_fill_lba < 198) {
            uint32_t free_slot = dut->host_last_slot;
            while (dut->host_replay_busy) step_tick();
            host_write_slot(free_slot, 1, next_fill_lba, false);
            ++next_fill_lba;
        }
    }

    // 4. Seek to uncached LBA 310 -> force miss + refill into slot 5
    core_read_sector(1, 310, true, true, 5);

    // 5. Switch disc generation to 2 (invalidate all gen=1 slots); verify LBA 190 misses under gen=2
    host_invalidate(2);
    core_read_sector(2, 190, true, true, 0);

    std::cout << "PASS d2_cd_ring toc=400 seq=48 miss_seek=1 gen_inval=1 ticks=" << ticks << "\n";
    delete dut;
    return 0;
}
