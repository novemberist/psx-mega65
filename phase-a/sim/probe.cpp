#include "Vprobe_tb.h"
#include "sdram.hpp"
#include <algorithm>
#include <deque>
#include <fstream>
#include <iostream>
#include <numeric>
#include <string>

constexpr uint64_t period = TEST_MHZ * 1000;
constexpr uint64_t words = FAST_TEST ? 4096 : 1 << 23;
constexpr uint64_t magic = 0x315f413434553652ULL;
using Buffer = std::array<uint64_t,320>;

struct Oracle {
    struct Transfer { unsigned kind, bytes; bool write; };
    struct Counters {
        uint64_t arrivals=0, issued=0, beats=0, retired=0, all_bytes=0, window_count=0;
        uint64_t useful=0, high=0, backlog=0, max_ms=0;
    };
    std::array<Counters, 4> count;
    std::array<unsigned, 4> rate;
    std::deque<Transfer> flight;
    std::deque<uint64_t> dates;
    std::array<uint64_t,256> histogram{};
    uint64_t time=0, window_ticks=0, physical=0, padding=0, max_delay=0, total_delay=0;
    uint64_t late=0, turns=0, pre=0, act=0, ref=0;
    int direction=-1;

    explicit Oracle(bool stress) : rate(stress ? std::array<unsigned,4>{7500,2592,864,720}
                                                : std::array<unsigned,4>{5000,1440,288,578}) {}
    void tick(const Vprobe_tb& d, const Sdram& m) {
        if (!d.load) return;
        if (d.window) {
            ++window_ticks;
            for (unsigned k=0; k<4; ++k) {
                auto& c = count[k];
                uint64_t deadline = (period * c.arrivals + rate[k] - 1) / rate[k];
                m.check(((d.arrivals >> k) & 1) == (deadline == time), "wrong offer schedule");
                if (time == deadline) {
                    ++c.arrivals;
                    if (k == 1) dates.push_back(time);
                }
            }
        } else m.check(d.arrivals == 0, "arrival during drain");
        if (d.retire) {
            m.check(!flight.empty(), "unexpected workload completion");
            auto q = flight.front();
            flight.pop_front();
            auto& c = count[q.kind];
            if (q.kind == 1) {
                m.check(!dates.empty(), "unsolicited read");
                uint64_t delay = time - dates.front();
                dates.pop_front();
                ++histogram[std::min<uint64_t>(255, delay)];
                total_delay += delay;
                max_delay = std::max(max_delay, delay);
                late += delay > 255;
            }
            if (q.bytes) {
                ++c.retired;
                c.all_bytes += q.bytes;
                if (d.window) {
                    ++c.window_count;
                    c.useful += q.bytes;
                }
            }
            if (d.window) {
                physical += 8;
                if (q.write && q.kind == 0) padding += 4;
                if (direction >= 0 && direction != q.write) ++turns;
                direction = q.write;
            }
        }
        if (d.accepted) {
            unsigned a = d.word_index;
            unsigned type = a < (1u<<21) ? 0 : (a < 0x210000 ? 1 : (a < 0x218000 ? 2 : 3));
            auto& c = count[type];
            m.check(c.arrivals > c.issued, "issue without offer");
            unsigned credit = 0;
            if (type == 0) {
                unsigned op = c.issued % 5, slot = c.issued % 8;
                unsigned expected = ((c.issued / 8) % 1024) * 256 + (op >= 3 ? 128 : 0) + slot * 2 + c.beats;
                m.check(a == expected && d.write == (op >= 3), "CPU order, row or direction");
                m.check(d.mask == (op < 3 ? 255 : (slot % 2 ? 240 : 15)), "CPU mask");
                if (op) credit = 4;
                else if (c.beats) credit = 16;
            } else if (type == 1) {
                m.check(a == 0x200000 + (c.issued % 65536) && !d.write, "short VRAM address");
                credit = 8;
            } else {
                m.check(a == (type == 2 ? 0x210000 : 0x218000) + (c.issued % 4096) * 8 + c.beats,
                        "long VRAM address");
                m.check(d.write == (type == 3) && d.mask == 255, "long VRAM direction");
                if (c.beats == 7) credit = 64;
            }
            flight.push_back({type, credit, bool(d.write)});
            if (credit) { ++c.issued; c.beats = 0; }
            else ++c.beats;
        }
        ++time;
        for (auto& c: count) {
            c.high = std::max(c.high, c.arrivals - c.retired);
            if (d.window && time % period == 0) {
                c.backlog = c.arrivals - c.retired;
                c.max_ms = std::max(c.max_ms, c.backlog);
            }
        }
    }

    void verify(const Buffer& b, const Sdram& m, int mode) {
        const auto eq = [&b](unsigned i, uint64_t n) {
            if (b[i] != n)
                throw std::runtime_error("counter " + std::to_string(i) + ": got " +
                    std::to_string(b[i]) + ", expected " + std::to_string(n));
        };
        bool load = mode == 1 || mode == 2;
        bool fault = mode == 4;
        eq(0, magic); eq(1, TEST_MHZ); eq(2, mode);
        eq(3, 32 + 64 * FAST_TEST + int(fault));
        eq(4, m.reads + m.writes); eq(5, b[4]); eq(6, fault);
        eq(7, fault ? 0x1ffff8 : 0);
        eq(8, fault ? 0x0123456789abcdeeULL : 0);
        eq(9, fault ? 0x0123456789abcdefULL : 0);
        eq(10, fault ? 2 : 0); eq(11, 3 * words + 1025);
        eq(12, m.refreshes); eq(13, m.max_gap); eq(14, m.activates); eq(15, m.precharges);
        eq(16, 0x65a15eed); eq(18, window_ticks); eq(19, time-window_ticks);
        eq(20, count[1].retired); eq(21, total_delay); eq(22, max_delay); eq(23, late);
        eq(24, physical); eq(25, padding); eq(26, ref); eq(27, act); eq(28, pre); eq(29, turns);
        eq(30, load ? 40960 : 0); eq(31, 3);
        eq(18, load ? TEST_MS * period : 0);
        for (unsigned k=0; k<4; ++k) {
            auto& c = count[k];
            const unsigned pos = 32 + 8*k;
            eq(pos, c.arrivals); eq(pos+1, c.window_count); eq(pos+2, c.useful);
            eq(pos+3, c.high); eq(pos+4, c.backlog); eq(pos+5, c.retired);
            eq(pos+6, c.all_bytes); eq(pos+7, c.max_ms);
            eq(pos, load ? TEST_MS * rate[k] : 0);
            m.check(c.arrivals == c.issued && c.issued == c.retired && c.beats == 0, "lost requests");
        }
        for (int i=0; i<256; ++i) eq(64+i, histogram[i]);
        m.check(flight.empty() && dates.empty(), "pending commands");
    }
};

static uint64_t pattern(unsigned i) {
    auto mix = [](uint32_t x) {
        x ^= x << 13;
        x ^= x >> 17;
        return uint32_t(x ^ (x << 5));
    };
    uint32_t lo = mix(i ^ 0x65a15eed);
    return (uint64_t(mix(lo ^ 0xb4d237c1)) << 32) | lo;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc != 3) throw std::runtime_error("usage: Vprobe_tb MODE OUTPUT");
    int mode = std::stoi(argv[1]);
    Vprobe_tb dut;
    Sdram ram(TEST_MHZ);
    Oracle stats(mode == 2);
    // Test mode 5 simulates a stuck bank-select pin. The DUT is unaware.
    if (mode == 5) ram.wired_mask &= ~(1u << 24);
    dut.mode = mode == 5 ? 0 : mode;
    dut.select_word = 0;
    for (int64_t tick=0; ; ++tick) {
        ram.check(tick < 400000000 + int64_t(TEST_MS) * 1000000, "test timeout");
        dut.rst = tick < 4;
        dut.go = tick == 4;
        dut.clk = 0;
        dut.dq_in = ram.dq();
        dut.eval();
        bool in_window = dut.window;
        stats.tick(dut, ram);
        dut.clk = 1;
        dut.eval();
        ram.edge(dut);
        if (in_window) {
            stats.ref += dut.command == 1;
            stats.act += dut.command == 3;
            stats.pre += dut.command == 2;
        }
        if (dut.finished) break;
    }
    Buffer b{};
    for (unsigned i=0; i<b.size(); ++i) {
        dut.select_word = i < 64 ? i : 256+i-64;
        for (int n=0; n<4; ++n) {
            dut.clk = 0; dut.eval();
            dut.clk = 1; dut.eval();
        }
        b[i] = dut.result;
    }
    if (mode == 5) {
        ram.check((b[3]&31) == 1 && b[6] > 0 && b[7] == 0 && b[10] == 7, "undetected bank alias");
        ram.check(b[8] != b[9], "invalid alias record");
    } else {
        stats.verify(b, ram, mode);
        if (!FAST_TEST && mode == 0)
            for (unsigned i=0; i<(1u<<23); ++i)
                ram.check(ram.peek(i*8) == pattern(i), "final content mismatch");
    }
    std::ofstream out(argv[2], std::ios::binary);
    out.write(reinterpret_cast<const char*>(b.data()), sizeof b);
    out.close();
    if (!out) throw std::runtime_error("counter dump failed");
    std::cout << TEST_MHZ << " MHz, mode " << mode << ": " << ram.t << " CK, " << b[4]
              << " BL4, errors " << b[6] << ", drain " << b[19] << ", short mean "
              << (b[20] ? double(b[21])/b[20] : 0) << " CK" << std::endl;
    dut.final();
}

