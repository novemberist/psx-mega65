// Event-level oracle for the A4/A5 schedule. No RTL, memory contents, I/O
// delays or measured values are used. Emits only the workload counters.
// All times refer to rising edges of u44_logic, starting at the first offer.
#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <map>
#include <stdexcept>
#include <string>

using Tick = std::int64_t;
using Counters = std::array<std::uint64_t,320>;
using Four = std::array<Tick,4>;
constexpr Tick infinity = std::numeric_limits<Tick>::max()/4;
enum Class { CPU, SHORT, STREAM, DRAW };
struct Timing {
    Tick period, refresh, rc, rp, ras, recovery;
    explicit Timing(int mhz) : period(1000LL*mhz), refresh(period/128-32+1),
        rc((60*mhz+999)/1000), rp((18*mhz+999)/1000),
        ras((42*mhz+999)/1000), recovery((12*mhz+999)/1000) {}
};

struct Bus {
    // At -11 the last BIST read has been accepted in bank 3. Only banks
    // 0 and 1 are subsequently used. Clock -4 is the first legal PRE.
    Tick available = -7;
    Tick pre_at = -4;
    Tick write_at = -2;
    Tick due;
    int row[2] = {-1,-1};
    bool pre_carry = false, ref_carry = false;

    void maintain(const Timing& p, Tick before, Tick end, Counters& b) {
        while (due <= before) {
            Tick close = std::max({available, pre_at, due});
            Tick ref = close + p.rp;
            if (close >= 0 && close < end) ++b[28];
            if (ref >= 0 && ref < end) ++b[26];
            // A PRE/REF pair is indivisible, even if a block ends between
            // its two commands. Credit a later command to the next block.
            if (close >= end) pre_carry = true;
            if (ref >= end) ref_carry = true;
            row[0] = row[1] = -1;
            available = ref + p.rc;
            due = ref + p.refresh;
        }
    }

    Tick issue(const Timing& p, Tick offer, int bank, int target, bool write, Tick end, Counters& b) {
        for (;;) {
            Tick now = std::max(available, offer);
            if (row[bank] >= 0 && row[bank] != target) now = std::max(now, pre_at);
            if (row[bank] == target && write) now = std::max(now, write_at);
            if (now >= due) {
                maintain(p, now, end, b);
            } else if (row[bank] < 0) {
                row[bank] = target;
                if (now < end) ++b[27];
                available = now + p.rp;
                pre_at = std::max(pre_at, now + p.ras);
            } else if (row[bank] != target) {
                row[bank] = -1;
                if (now < end) ++b[28];
                available = now + p.rp;
            } else {
                available = now + 4;
                pre_at = now + (write ? 3 + p.recovery : 7);
                if (!write) write_at = now + 9;
                return now;
            }
        }
    }
};

struct Run {
    Timing p;
    Bus bus;
    Tick ms, end;
    Four rate, issued{}, beat{}, arrival{};
    int credit = 5, previous = -1;
    bool draw_first = false;
    Tick next_selection = 0, last_finish = -1;
    Counters b{};

    Run(int mhz, bool stress, Tick length, Tick refresh_phase)
        : p(mhz), bus{}, ms(length), end(length*p.period),
          rate(stress ? Four{7500,2592,864,720} : Four{5000,1440,288,578}) {
        bus.due = refresh_phase;
        b[18] = end;
    }
    int pick(Tick select) const {
        if (arrival[SHORT] < select) return SHORT;
        for (auto k : {CPU, STREAM, DRAW}) if (beat[k]) return k;
        bool have_stream = arrival[STREAM] < select, have_draw = arrival[DRAW] < select;
        if (arrival[CPU] < select && (credit || (!have_stream && !have_draw))) return CPU;
        if (have_draw && (draw_first || !have_stream)) return DRAW;
        if (!have_stream) throw std::logic_error("Selected an empty stream");
        return STREAM;
    }
    void request(int k, Tick when) {
        Tick n = issued[k];
        int op = n%5;
        int word_count = k == CPU ? (op ? 1 : 2) : k == SHORT ? 1 : 8;
        int row = k == CPU ? (n/8)%1024 : k == SHORT ? (n/256)%256 :
                  (k == STREAM ? 256 : 384) + (n/32)%128;
        bool write = k == DRAW || (k == CPU && op >= 3);
        Tick command = bus.issue(p, when, k != CPU, row, write, end, b);
        next_selection = command + 1;
        Tick finish = command + (write ? 4 : 9);
        if (finish <= last_finish) throw std::logic_error("Out-of-order completion");
        last_finish = finish;
        if (finish < end) {
            b[24] += 8;
            if (k == CPU && write) b[25] += 4;
            if (previous != -1 && previous != write) ++b[29];
            previous = write;
        }
        if (++beat[k] != word_count) return;
        beat[k] = 0;
        if (k == CPU && credit) --credit;
        if (k == STREAM || k == DRAW) {
            credit = 5;
            draw_first = k == STREAM;
        }
        if (k == SHORT) {
            Tick latency = finish - arrival[k];
            ++b[20];
            b[21] += latency;
            b[22] = std::max(b[22], std::uint64_t(latency));
            if (latency > 255) ++b[23];
            ++b[64 + std::min<Tick>(255, latency)];
        }
        int bytes = k == CPU ? (op ? 4 : 16) : k == SHORT ? 8 : 64;
        int i = 32 + k*8;
        if (finish < end) {
            ++b[i+1];
            b[i+2] += bytes;
        }
        // Immediately before each in-order completion we know exactly
        // how many prior offers can be outstanding, also at ms boundaries.
        Tick offered_before = std::min(ms*rate[k], (finish-1)*rate[k]/p.period + 1);
        Tick at_boundary = std::min(ms,finish/p.period)*rate[k];
        b[i+3] = std::max(b[i+3], std::uint64_t(offered_before - n));
        if (at_boundary > n) b[i+7] = std::max(b[i+7], std::uint64_t(at_boundary - n));
        b[i+6] += bytes;
        ++issued[k];
        arrival[k] = issued[k] == ms*rate[k] ? infinity :
                     (issued[k]*p.period + rate[k] - 1)/rate[k];
    }
    void execute() {
        for (;;) {
            Tick first = *std::min_element(arrival.begin(), arrival.end());
            if (first == infinity) break;
            Tick select = std::max(next_selection, first+1);
            request(pick(select), select + 1);
        }
        bus.maintain(p, end-1, end, b);
        b[19] = std::max<Tick>(0,last_finish+1-end);
        for (int k = 0; k < 4; ++k) {
            int i = 32 + k*8;
            b[i] = b[i+5] = ms*rate[k];
            b[i+4] = b[i] - b[i+1];
        }
    }
};

// Sixteen milliseconds of M end on a row boundary in every class.
// On an empty queue, shift the four disjoint address regions cyclically
// so that the next request again has index zero. Only row equality affects
// scheduling. Preserve open rows, guards, refresh and arbitration state.
constexpr int block_ms = 16;
using State = std::array<Tick,11>;
struct Transition {
    State next;
    Counters data;
};

int translate(int row, int first, int width, int rows) {
    return first + (row - first + width - rows%width)%width;
}

Transition advance(int mhz, const State& s) {
    Run q(mhz,false,block_ms,s[3]);
    q.bus.available = s[0]; q.bus.pre_at = s[1]; q.bus.write_at = s[2];
    q.bus.row[0] = s[4]; q.bus.row[1] = s[5];
    q.credit = s[6]; q.draw_first = s[7]; q.previous = s[8];
    q.b[28] = s[9]; q.b[26] = s[10];
    q.execute();
    if (q.last_finish >= q.end || q.b[19] || q.beat != Four{})
        throw std::logic_error("Cannot fold a block with unfinished transactions");
    for (int k = 0; k < 4; ++k)
        if (q.issued[k] != q.rate[k]*block_ms || q.b[36+8*k])
            throw std::logic_error("Incomplete block");
    auto later = [&q](Tick t) { return std::max<Tick>(0,t-q.end); };
    auto& bus = q.bus;
    int a = bus.row[0], b = bus.row[1];
    if (a >= 0) a = translate(a,0,1024,block_ms*5000/8);
    if (b >= 384) b = translate(b,384,128,block_ms*578/32);
    else if (b >= 256) b = translate(b,256,128,block_ms*288/32);
    else if (b >= 0) b = translate(b,0,256,block_ms*1440/256);
    return {{later(bus.available),later(bus.pre_at),later(bus.write_at),bus.due-q.end,
             a,b,q.credit,q.draw_first,q.previous,bus.pre_carry,bus.ref_carry}, q.b};
}

bool peak(std::size_t i) {
    return i == 22 || (i >= 32 && i < 64 && (i%8 == 3 || i%8 == 7));
}

struct Periodic {
    std::map<State,Transition> edges;
    Tick longest = 0;
    Counters simulate(int mhz, Tick duration, Tick offset) {
        State s = {-7,-4,-2,offset,-1,-1,5,0,-1,0,0};
        Counters result{};
        std::map<State,std::pair<Tick,Counters>> visited;
        Tick total = duration / block_ms, k = 0;
        while (k < total) {
            auto prior = visited.find(s);
            if (prior != visited.end()) {
                Tick length = k-prior->second.first;
                Tick repeat = (total-k)/length;
                if (repeat) {
                    for (std::size_t j=0; j<result.size(); ++j)
                        if (!peak(j)) result[j] += (result[j]-prior->second.second[j])*repeat;
                    k += repeat*length;
                    continue;
                }
            } else visited.emplace(s,std::make_pair(k,result));
            auto it = edges.find(s);
            if (it == edges.end()) it = edges.emplace(s,advance(mhz,s)).first;
            const auto& segment = it->second;
            for (std::size_t j=0; j<result.size(); ++j)
                result[j] = peak(j) ? std::max(result[j],segment.data[j]) : result[j]+segment.data[j];
            s = segment.next;
            ++k;
        }
        longest = std::max(longest,Tick(visited.size()));
        return result;
    }
};

int main(int argc, char **argv) {
    if (argc != 5) throw std::runtime_error("usage: schedule MHZ M_S_or_D MILLISECONDS DEST");
    int mhz = std::stoi(argv[1]);
    std::string mode = argv[2];
    int duration = std::stoi(argv[3]);
    if ((mhz != 100 && mhz != 110 && mhz != 133 && mhz != 162)
         || (mode != "S" && mode != "M" && mode != "D") || duration < 1 ||
         (mode == "D" ? (duration > 1800000 || duration % block_ms != 0) : duration > 100))
        throw std::runtime_error("Unsupported workload");
    std::ofstream out(argv[4], std::ios::binary);
    Periodic cache;
    for (Tick offset=-4; offset<Timing(mhz).refresh; ++offset) {
        if (mode == "D") {
            Counters b = cache.simulate(mhz,duration,offset);
            out.write(reinterpret_cast<const char*>(b.data()),sizeof(Counters));
        } else {
            Run model(mhz,mode == "S",duration,offset);
            model.execute();
            out.write(reinterpret_cast<const char*>(model.b.data()),sizeof(Counters));
        }
    }
    if (mode == "D") std::cout << mhz << " MHz " << duration << " ms " << cache.edges.size()
        << " states, longest traversal " << cache.longest << " distinct blocks\n";
    if (!out) throw std::runtime_error("Write failed");
}
