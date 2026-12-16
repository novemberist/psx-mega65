// Independent digital pin monitor for the subset of ISSI SDR commands used here.
// The model samples outgoing pins once per CK, drives DQ at the assumed FPGA
// capture edge and rejects timing violations. It cannot measure analog margins.
#pragma once
#include <array>
#include <cstdint>
#include <sstream>
#include <stdexcept>
#include <vector>

struct Sdram {
    using Tick = int64_t;
    static constexpr Tick NEVER = -1000000000;
    struct Bank {
        int row = -1;
        Tick act = NEVER, pre = NEVER, last_write = NEVER, read = NEVER;
    };
    struct Return {
        Tick capture = NEVER;
        uint16_t data = 0;
    };
    std::array<Bank, 4> bank{};
    std::array<Return, 16> returns{};
    std::array<int, 16> dqm_history{};
    std::vector<uint16_t> memory;
    Tick t = 0, cke_start = NEVER, prior_act = NEVER, prior_ref = NEVER;
    Tick prior_mrs = NEVER, prior_read = NEVER, prior_column = NEVER, max_gap = 0;
    Tick activates = 0, precharges = 0, refreshes = 0, reads = 0, writes = 0;
    Tick read_turns = 0, write_turns = 0, masked_bytes = 0;
    int init = 0, beats = 0, write_bank = 0;
    unsigned word = 0, wired_mask = 0x1ffffff;
    bool last_was_write = false;
    const int mhz;
    explicit Sdram(int freq) : memory(1u << 25, 0x6969), mhz(freq) {}

    void check(bool valid, const char* message) const {
        if (!valid)
            throw std::runtime_error("SDRAM CK " + std::to_string(t) + ": " + message);
    }
    void ns(Tick since, int limit, const char* name) const {
        check((t - since) * 1000 >= Tick(limit) * mhz, name);
    }
    // A poisoned bus makes sampling one tick too early/late visible.
    uint16_t dq() const {
        const auto& slot = returns[t % 16];
        if (slot.capture != t) return uint16_t((t * 31547) ^ 0x93f1);
        // DQM is sampled two CK before the data-valid edge, one more
        // cycle before this FPGA capture. See ISSI Rev. B1 pp. 19, 26.
        check(dqm_history[(t - 3) % 16] == 0, "DQM suppressed a read beat");
        return slot.data;
    }
    static unsigned offset(unsigned ba, unsigned row, unsigned col) {
        return (ba << 23) | (row << 10) | col;
    }
    uint64_t peek(unsigned byte_addr) const {
        uint64_t value = 0;
        for (int i = 0; i < 4; ++i)
            value |= uint64_t(memory[((byte_addr / 2) + i) & wired_mask]) << (16 * i);
        return value;
    }
    template<class Pins>
    void edge(const Pins& p) {
        const int op = p.cs_n ? 7 : p.command;
        const unsigned a = p.a, b = p.ba;
        dqm_history[t % 16] = p.dqm;
        if (!p.cke) {
            check(init == 0 && p.dq_oe == 0 && op == 7, "unexpected clock disable");
            ++t;
            return;
        }
        if (cke_start == NEVER) cke_start = t;
        if (init >= 4) {
            check((t - prior_ref) * 128 <= Tick(mhz) * 1000, "refresh deadline");
            for (const auto& k : bank)
                if (k.row >= 0) check((t - k.act) * 1000 <= 100000 * mhz, "tRAS max");
        }
        if (op != 7) {
            ns(cke_start, 100000, "power-up <100 us");
            ns(prior_ref, 60, "tRC after REF");
            ns(prior_mrs, 12, "tMRD");
            if (init < 4) {
                constexpr int required[4] = {2, 1, 1, 0};
                check(op == required[init], "invalid initialization order");
                check(p.dqm == 3, "DQM must mask startup");
            }
        }
        auto& current = bank[b];
        switch (op) {
        case 7: break;
        case 2: { // PRECHARGE
            const bool all = (a & 0x400) != 0;
            check(init > 0 || all, "first precharge must cover all banks");
            for (unsigned i = 0; i < 4; ++i) {
                if (!all && i != b) continue;
                auto& k = bank[i];
                if (k.row >= 0) {
                    ns(k.act, 42, "tRAS");
                    ns(k.last_write, 12, "tDPL");
                    check(t - k.read >= 4, "read burst terminated");
                }
                k.pre = t;
                k.row = -1;
            }
            if (init == 0) ++init;
            else ++precharges;
            break;
        }
        case 1: // AUTO REFRESH
            for (const auto& k : bank) {
                check(k.row < 0, "refresh with open bank");
                ns(k.pre, 18, "tRP before REF");
            }
            if (init < 4) ++init;
            else {
                ++refreshes;
                if (t - prior_ref > max_gap) max_gap = t - prior_ref;
            }
            prior_ref = t;
            break;
        case 0:
            check(init == 3 && a == 0x32 && b == 0, "expected BL4, CL3, sequential");
            prior_mrs = t;
            ++init;
            break;
        case 3: // ACTIVE
            check(current.row < 0, "ACT on open bank");
            ns(current.pre, 18, "tRP before ACT");
            ns(current.act, 60, "tRC before ACT");
            ns(prior_act, 12, "tRRD");
            current.row = int(a);
            prior_act = current.act = t;
            ++activates;
            break;
        case 4:
        case 5: {
            check(current.row >= 0, "column command to closed bank");
            check((a & ~0x3fcU) == 0, "unaligned BL4 or auto-precharge");
            check(t - prior_column >= 4, "overlapping BL4 commands");
            ns(current.act, 18, "tRCD");
            const unsigned start = offset(b, current.row, a);
            if (op == 4) {
                check(t - prior_read >= 9, "no high-Z guard for read to write");
                if (!last_was_write && reads) ++write_turns;
                word = start;
                write_bank = b;
                beats = 4;
                ++writes;
            } else {
                if (last_was_write) ++read_turns;
                current.read = prior_read = t;
                for (int i = 0; i < 4; ++i) {
                    constexpr int cas_latency = 3;
                    Tick valid = t + cas_latency + i;
                    Tick capture = valid + 1;
                    returns[capture % 16] = {capture, memory[(start + i) & wired_mask]};
                }
                ++reads;
            }
            last_was_write = op == 4;
            prior_column = t;
            break;
        }
        default: check(false, "unsupported command");
        }
        if (beats) {
            check(p.dq_oe == 0xffff, "floating write bus");
            uint16_t& data = memory[(word++) & wired_mask];
            const uint16_t mask = (p.dqm & 1 ? 0x00ff : 0) | (p.dqm & 2 ? 0xff00 : 0);
            data = (data & mask) | (p.dq_out & ~mask);
            masked_bytes += (p.dqm & 1) + (p.dqm >> 1);
            bank[write_bank].last_write = t;
            --beats;
        } else check(p.dq_oe == 0, "FPGA drives DQ outside WRITE");
        ++t;
    }
};
