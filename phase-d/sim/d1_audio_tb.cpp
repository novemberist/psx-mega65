#include "Vd1_audio_tb.h"
#include "verilated.h"

#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <string>
#include <vector>

static uint32_t crc32_update(uint32_t crc, const uint8_t* data, size_t len) {
    crc = ~crc;
    for (size_t i = 0; i < len; ++i) {
        crc ^= data[i];
        for (int b = 0; b < 8; ++b) {
            crc = (crc >> 1) ^ ((crc & 1) ? 0xEDB88320u : 0u);
        }
    }
    return ~crc;
}

static std::vector<uint32_t> load_hex32(const std::string& path) {
    std::vector<uint32_t> out;
    std::ifstream in(path);
    if (!in) {
        std::cerr << "Failed to open " << path << "\n";
        std::exit(2);
    }
    std::string line;
    while (in >> line) {
        out.push_back(static_cast<uint32_t>(std::stoul(line, nullptr, 16)));
    }
    return out;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    bool negative = false;
    std::string vec_dir = "build/phase-d/verilator/d1_audio";
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--negative") == 0) negative = true;
        else if (std::strcmp(argv[i], "--vectors") == 0 && i + 1 < argc) vec_dir = argv[++i];
    }

    auto in_vec  = load_hex32(vec_dir + "/audio_in.hex");
    auto exp_vec = load_hex32(vec_dir + "/audio_expected.hex");
    if (negative && !exp_vec.empty()) {
        exp_vec[1234] ^= 0x00010000u;
    }

    Vd1_audio_tb* dut = new Vd1_audio_tb;
    dut->fir_clk = 0;
    dut->fir_reset = 1;
    dut->fir_tick = 0;
    dut->fir_pcm_in = 0;
    dut->fir_available = 0;

    dut->clk1x = 0;
    dut->rst_1x = 1;
    dut->core_paused = 0;
    dut->sound_left = 0;
    dut->sound_right = 0;
    dut->clk_aud = 0;
    dut->rst_aud = 1;
    dut->eval();

    auto step_fir = [&](uint8_t reset, uint8_t tick) {
        dut->fir_reset = reset;
        dut->fir_tick  = tick;
        dut->fir_clk   = 0;
        dut->eval();
        dut->fir_clk   = 1;
        dut->eval();
        dut->fir_clk   = 0;
        dut->eval();
    };

    // Test A: Bit-exact 4410 -> 4800 polyphase FIR check
    for (int i = 0; i < 4; ++i) step_fir(1, 0);

    size_t in_idx = 0;
    size_t out_idx = 0;
    uint32_t fir_crc = 0;
    const size_t n_out = exp_vec.size();

    for (size_t sample = 0; sample < n_out; ++sample) {
        for (int cyc = 0; cyc < 256; ++cyc) {
            dut->fir_available = (in_idx < in_vec.size()) ? 1 : 0;
            dut->fir_pcm_in    = (in_idx < in_vec.size()) ? in_vec[in_idx] : 0;

            uint8_t tick = (cyc == 0) ? 1 : 0;
            dut->fir_reset = 0;
            dut->fir_tick  = tick;
            dut->fir_clk   = 0;
            dut->eval();
            bool do_pop = (dut->fir_pop != 0);
            dut->fir_clk   = 1;
            dut->eval();

            if (do_pop) {
                if (in_idx >= in_vec.size()) {
                    std::cerr << "Input underflow in Test A at out=" << out_idx << "\n";
                    return 1;
                }
                ++in_idx;
            }
            if (dut->fir_fault) {
                std::cerr << "Unexpected FIR fault in Test A at out=" << out_idx << "\n";
                return 1;
            }
            if (dut->fir_valid) {
                if (out_idx >= exp_vec.size()) {
                    std::cerr << "Extra FIR output sample\n";
                    return 1;
                }
                uint32_t got = dut->fir_pcm_out;
                if (got != exp_vec[out_idx]) {
                    std::cerr << "FIR mismatch at idx=" << out_idx
                              << " got=0x" << std::hex << std::setw(8) << std::setfill('0') << got
                              << " exp=0x" << std::setw(8) << exp_vec[out_idx] << std::dec << "\n";
                    return 1;
                }
                int16_t l = static_cast<int16_t>((got >> 16) & 0xFFFF);
                int16_t r = static_cast<int16_t>(got & 0xFFFF);
                uint8_t le[4] = {
                    static_cast<uint8_t>(l & 0xFF), static_cast<uint8_t>((l >> 8) & 0xFF),
                    static_cast<uint8_t>(r & 0xFF), static_cast<uint8_t>((r >> 8) & 0xFF)
                };
                fir_crc = crc32_update(fir_crc, le, 4);
                ++out_idx;
            }
            dut->fir_clk = 0;
            dut->eval();
        }
    }
    if (out_idx != n_out || in_idx != in_vec.size()) {
        std::cerr << "Test A incomplete: out=" << out_idx << "/" << n_out
                  << " in=" << in_idx << "/" << in_vec.size() << "\n";
        return 1;
    }

    // Test B: Dual-clock d1_audio_path (33.8688 MHz <-> 12.288 MHz + +/-200 ppm drift + pause/resume)
    // Use 1 ns virtual step with 64-bit fixed-point phase accumulators (2 phases per cycle).
    // Grid tick = 200 MHz (5 ns): half-cycle increment = freq_hz * 2 / 200e6 in Q32.
    uint64_t acc_1x = 0;
    uint64_t acc_aud = 0;
    auto hz_to_step = [](double hz) -> uint64_t {
        return static_cast<uint64_t>(std::llround((hz * 2.0 / 200000000.0) * (double)(1ULL << 32)));
    };
    const uint64_t step_aud = hz_to_step(12288000.0);
    uint64_t step_1x = hz_to_step(33868800.0);

    const uint64_t ticks_per_ms = 200000ULL;
    const uint64_t t_nom_end   = 50ULL * ticks_per_ms;   // 0..50 ms: nominal clocks
    const uint64_t t_fast_end  = 70ULL * ticks_per_ms;   // 50..70 ms: +200 ppm clk1x
    const uint64_t t_slow_end  = 90ULL * ticks_per_ms;   // 70..90 ms: -200 ppm clk1x
    const uint64_t t_pause_end = 95ULL * ticks_per_ms;   // 90..95 ms: paused
    const uint64_t t_total     = 110ULL * ticks_per_ms;  // 95..110 ms: resume nominal

    uint64_t valid_nom = 0;
    uint64_t valid_post_resume = 0;
    uint64_t nonzero_nom = 0;
    uint64_t nonzero_resume = 0;
    uint32_t max_lvl_nom = 0, min_lvl_nom = 64;
    uint32_t nom_under = 0, nom_over = 0;
    uint64_t sample_44k_idx = 0;
    uint32_t last_clk1x_cnt = 0;
    const double kPi = 3.14159265358979323846;

    for (uint64_t t = 0; t < t_total; ++t) {
        dut->rst_1x  = (t < 200) ? 1 : 0;
        dut->rst_aud = (t < 200) ? 1 : 0;
        dut->core_paused = (t >= t_slow_end && t < t_pause_end) ? 1 : 0;

        if (t == t_nom_end)   step_1x = hz_to_step(33868800.0 * 1.0002);
        if (t == t_fast_end)  step_1x = hz_to_step(33868800.0 * 0.9998);
        if (t == t_slow_end)  step_1x = hz_to_step(33868800.0);

        acc_1x  += step_1x;
        acc_aud += step_aud;
        bool edge_1x = false, edge_aud = false;
        if (acc_1x >= (1ULL << 32)) {
            acc_1x -= (1ULL << 32);
            dut->clk1x ^= 1;
            edge_1x = (dut->clk1x == 1);
        }
        if (acc_aud >= (1ULL << 32)) {
            acc_aud -= (1ULL << 32);
            dut->clk_aud ^= 1;
            edge_aud = (dut->clk_aud == 1);
        }

        if (edge_1x && !dut->rst_1x && !dut->core_paused) {
            if (++last_clk1x_cnt >= 768) {
                last_clk1x_cnt = 0;
                double ph = static_cast<double>(sample_44k_idx);
                int16_t l = static_cast<int16_t>(std::llround(16000.0 * std::sin(2.0 * kPi * ph * 1000.0 / 44100.0)));
                int16_t r = static_cast<int16_t>(std::llround(14000.0 * std::sin(2.0 * kPi * ph * 11000.0 / 44100.0)));
                dut->sound_left  = static_cast<uint16_t>(l);
                dut->sound_right = static_cast<uint16_t>(r);
                ++sample_44k_idx;
            }
        }

        dut->eval();

        if (edge_aud && !dut->rst_aud) {
            if (dut->active && t < t_nom_end) {
                if (dut->fifo_level > max_lvl_nom) max_lvl_nom = dut->fifo_level;
                if (dut->fifo_level < min_lvl_nom) min_lvl_nom = dut->fifo_level;
            }
            if (dut->aud_valid) {
                int16_t al = static_cast<int16_t>(dut->aud_left);
                int16_t ar = static_cast<int16_t>(dut->aud_right);
                if (t < t_nom_end) {
                    ++valid_nom;
                    if (al != 0 || ar != 0) ++nonzero_nom;
                } else if (t >= t_pause_end + 2 * ticks_per_ms) {
                    ++valid_post_resume;
                    if (al != 0 || ar != 0) ++nonzero_resume;
                }
            }
            if (t == t_nom_end - 1) {
                nom_under = dut->underrun_cnt;
                nom_over  = dut->overrun_cnt;
            }
        }
    }

    if (!dut->active || valid_nom < 2300 || nonzero_nom < 1500) {
        std::cerr << "Nominal dual-clock audio failed: active=" << (int)dut->active
                  << " valid_nom=" << valid_nom << " nonzero_nom=" << nonzero_nom << "\n";
        return 1;
    }
    if (nom_under != 0 || nom_over != 0) {
        std::cerr << "Unexpected nominal under/overrun: under=" << nom_under
                  << " over=" << nom_over << "\n";
        return 1;
    }
    if (valid_post_resume < 550 || nonzero_resume < 300) {
        std::cerr << "Resume after pause/drift failed: valid_resume=" << valid_post_resume
                  << " nonzero_resume=" << nonzero_resume << "\n";
        return 1;
    }

    std::cout << "PASS d1_audio fir_samples=" << out_idx
              << " fir_crc=" << std::hex << std::setw(8) << std::setfill('0') << fir_crc << std::dec
              << " valid_nom=" << valid_nom
              << " fifo_range=" << min_lvl_nom << ".." << max_lvl_nom
              << " nom_under=" << nom_under << " nom_over=" << nom_over
              << " valid_resume=" << valid_post_resume << "\n";
    delete dut;
    return 0;
}
