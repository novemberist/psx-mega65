#include "Vserial_tb.h"
#include "sdram.hpp"
#include <fstream>
#include <iostream>

static constexpr int clocks = (TEST_MHZ * 1000000 + 57600) / 115200;

struct Port {
    Sdram ram{TEST_MHZ};
    Vserial_tb dut;

    void advance(int count) {
        while (count-- > 0) {
            dut.clk = 0;
            dut.dq_in = ram.dq();
            dut.eval();
            dut.clk = 1;
            dut.eval();
            ram.edge(dut);
        }
    }

    void reset() {
        dut.rx = 1;
        dut.rst = 1;
        advance(8);
        dut.rst = 0;
    }

    void send(unsigned c) {
        dut.rx = 0;
        advance(clocks);
        for (int bit=0; bit<8; ++bit) {
            dut.rx = (c >> bit) & 1;
            advance(clocks);
        }
        dut.rx = 1;
        advance(clocks);
    }

    unsigned receive() {
        int remaining = 10000000;
        while (dut.tx && remaining--) advance(1);
        ram.check(remaining >= 0, "missing UART start bit");
        advance(clocks/2);
        ram.check(!dut.tx, "short UART start bit");
        unsigned c=0;
        for (int bit=0; bit<8; ++bit) {
            advance(clocks);
            c |= unsigned(dut.tx) << bit;
        }
        advance(clocks);
        ram.check(dut.tx, "missing UART stop bit");
        return c;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Port p;
    p.reset();
    for (char cmd: std::string("IFMS")) {
        if (cmd != 'I') {
            p.advance(2 * clocks);
            p.send('!'); // Unknown input must not start a new run.
            p.send(cmd);
        }
        std::string path = std::string(argv[1]) + "/" + cmd + ".frame";
        std::ofstream out(path, std::ios::binary);
        for (int i=0; i<2568; ++i) out.put(char(p.receive()));
        out.close();
        p.ram.check(bool(out), "UART output");
        std::cout << TEST_MHZ << " MHz " << cmd << ": 2568 bytes in 8N1 at "
                  << clocks << " CK per bit" << std::endl;
    }
    p.dut.final();
}
