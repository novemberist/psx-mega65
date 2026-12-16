// Boot the staged 100 MHz SystemVerilog top. Receive the initial I result
// through the serialized pin, without looking at internal engine registers.
#include "Vboard_tb.h"
#include "sdram.hpp"
#include <fstream>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc != 2) throw std::runtime_error("usage: Vboard_tb OUTPUT");
    Sdram ram(100);
    Vboard_tb board;
    auto advance = [&](int count) {
        while (count-- > 0) {
            ram.check(ram.t < 260000000, "boot timeout");
            board.reset_button_i = ram.t < 8;
            board.reference_i = ram.t & 1;
            board.dq_in = ram.dq();
            board.clk = 0;
            board.eval();
            board.clk = 1;
            board.eval();
            ram.check(!board.ck, "CK not low after output register edge");
            board.clk = 0;
            board.eval();
            ram.check(board.ck, "CK not high on sampling edge");
            ram.edge(board);
        }
    };
    advance(32);
    constexpr int ticks = 868;
    std::ofstream out(argv[1], std::ios::binary);
    for (int i=0; i<2568; ++i) {
        while (board.tx) advance(1);
        advance(ticks/2);
        ram.check(!board.tx, "missing start bit");
        unsigned byte=0;
        for (int bit=0; bit<8; ++bit) {
            advance(ticks);
            byte |= unsigned(board.tx) << bit;
        }
        advance(ticks);
        ram.check(board.tx, "missing stop bit");
        out.put(char(byte));
    }
    out.close();
    ram.check(bool(out), "capture write");
    board.final();
}
