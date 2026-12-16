#include "Vu44_controller.h"
#include "sdram.hpp"
#include <deque>
#include <iostream>
#include <random>
#include <unordered_map>

struct Request { unsigned address; uint64_t data; int mask; bool write; };

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vu44_controller dut;
    Sdram ram(TEST_MHZ);
    std::mt19937_64 random(0x65a11);
    std::unordered_map<unsigned, uint64_t> expected;
    std::deque<Request> requests, replies;
    for (unsigned bank = 0; bank < 4; ++bank) {
        for (unsigned off : {0u, 8u, 1016u, 1024u, 2040u, 2048u, 2056u, 0xfffff8u}) {
            unsigned a = bank << 24 | off;
            requests.push_back({a, random(), 255, true});
        }
    }
    for (const auto& req : requests) expected[req.address] = req.data;
    for (auto [addr, data] : expected) requests.push_back({addr, data, 0, false});
    for (unsigned bank = 0; bank < 4; ++bank) {
        for (int mask = 0; mask <= 255; ++mask) {
            unsigned a = bank << 24 | 0x7f8;
            uint64_t d = ~expected[a];
            requests.push_back({a, d, mask, true});
            for (int i = 0; i < 8; ++i)
                if (mask & (1 << i)) expected[a] ^= uint64_t(0xff) << (8 * i);
            requests.push_back({a, expected[a], 0, false});
        }
    }
    for (int i = 0; i < 30000; ++i) {
        unsigned a = ((random() % 4) << 24) | ((random() % 16) << 11) | (random() & 2040);
        const bool write = !expected.count(a) || (random() & 1);
        if (write) expected[a] = random();
        requests.push_back({a, expected[a], 255, write});
    }
    const auto count = requests.size();
    size_t max_inflight = 0;
    for (int i = 0; i < 1000000; ++i) {
        dut.rst = i < 4;
        dut.clk = 0;
        dut.valid = !requests.empty();
        if (dut.valid) {
            auto req = requests.front();
            dut.addr = req.address >> 3;
            dut.write = req.write;
            dut.wdata = req.data;
            dut.enables = req.mask;
        }
        dut.dq_in = ram.dq();
        dut.eval();
        if (!dut.rst && dut.done) {
            ram.check(!replies.empty(), "unexpected reply");
            auto exp = replies.front();
            replies.pop_front();
            ram.check(exp.write != dut.read_done, "reply type");
            ram.check(exp.write || dut.rdata == exp.data, "readback mismatch");
        }
        if (dut.ready) {
            ram.check(dut.valid, "accept without request");
            replies.push_back(requests.front());
            requests.pop_front();
            max_inflight = std::max(max_inflight, replies.size());
        }
        dut.clk = 1;
        dut.eval();
        ram.edge(dut);
        if (requests.empty() && replies.empty()) {
            ram.check(!dut.refresh_late && ram.max_gap == dut.max_refresh_gap, "refresh accounting");
            ram.check(ram.refreshes > 100 && max_inflight == 3, "missing coverage");
            std::cout << TEST_MHZ << "," << count << "," << ram.t << "," << ram.reads << ","
                      << ram.writes << "," << ram.masked_bytes << "," << ram.refreshes << ","
                      << ram.max_gap << "," << max_inflight << std::endl;
            dut.final();
            return 0;
        }
    }
    throw std::runtime_error("controller timeout");
}
