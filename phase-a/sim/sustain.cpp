// Event-level continuation across busy millisecond boundaries. The included
// direct model is the same one used for the striped 100 ms model comparison.
#include "stripe_model.hpp"
#include <utility>
constexpr int mhz = 110;
constexpr Tick duration_ms = 1800000;
constexpr Tick step_ms = 4;
constexpr Tick align_ms = 512;
using State = std::array<Tick,25>;

bool peak_field(std::size_t n) {
    return n == 22 || (n >= 32 && n < 64 && (n%8 == 3 || n%8 == 7));
}

// At a multiple of 512 ms each class has crossed an even integral number of
// rows. Translate within its own address range. Equality, bank and row parity
// are preserved. In particular this is not valid for arbitrary GPU traces.
Tick rotate_row(Tick row, int bank, Tick delta_ms) {
    if (row < 0) return row;
    Tick local = row - (bank == 2 ? 512 : 0);
    Tick base, width, count;
    if (!bank)             { base=0;   width=1024; count=delta_ms*7500/8; }
    else if (local < 256)  { base=0;   width=256;  count=delta_ms*1297/256; }
    else if (local < 384)  { base=256; width=128;  count=delta_ms*721/32; }
    else                   { base=384; width=128;  count=delta_ms*432/32; }
    if (delta_ms%align_ms || count%2 || local < base || local >= base+width
            || (bank && (local&1) != bank-1))
        throw std::logic_error("Invalid row or phase translation");
    return row - local + base + (local-base+width+count%width)%width;
}

// Store all state used by pick(), issue() and request(). A checkpoint is
// immediately after a scheduled column. Counters credit its completion up
// front, including any completion that lies after this logical boundary.
State save(const Run& q, Tick ms) {
    const auto& b = q.bus;
    Tick t = ms*q.p.period;
    Tick absolute = ms - ms%align_ms;
    State s = {b.available-t, b.pre_at-t, b.write_at-t, b.due-t,
               0,0,0, q.credit,q.draw_first,q.previous,q.next_selection-t,q.last_finish-t,ms%align_ms};
    if (b.pre_carry || b.ref_carry || q.last_finish >= q.end)
        throw std::logic_error("Checkpoint inside final tail");
    for (int k=0;k<3;++k) s[4+k]=rotate_row(b.row[k],k,-absolute);
    for (int k=0;k<4;++k) {
        if (q.arrival[k]==infinity) throw std::logic_error("Unexpected end of input");
        s[13+k*3] = q.issued[k] - ms*q.rate[k];
        s[14+k*3] = q.beat[k];
        s[15+k*3] = q.arrival[k]-t;
    }
    return s;
}

void restore(Run& q, const State& s, Tick ms) {
    Tick t=ms*q.p.period;
    auto& b=q.bus;
    b.available=t+s[0]; b.pre_at=t+s[1]; b.write_at=t+s[2]; b.due=t+s[3];
    for (int k=0;k<3;++k) b.row[k]=rotate_row(s[4+k],k,ms-s[12]);
    q.credit=s[7]; q.draw_first=s[8]; q.previous=s[9]; q.next_selection=t+s[10]; q.last_finish=t+s[11];
    for (int k=0;k<4;++k) {
        q.issued[k]=ms*q.rate[k]+s[13+k*3];
        q.beat[k]=s[14+k*3];
        q.arrival[k]=t+s[15+k*3];
    }
    if (save(q,ms)!=s) throw std::logic_error("Non-invertible state");
}

struct Edge { State next; Counters counts; };

struct Simulator {
    std::map<State,Edge> edges;
    Tick longest_ms=0, shortest_skip=duration_ms, most_skip=0;
    Tick max_period_ms=0;
    Counters run(Tick duration,Tick offset) {
        Run q(mhz,true,duration,offset);
        State state=save(q,0);
        std::map<State,std::pair<Tick,Counters>> visited;
        Tick at=0, skipped=0;
        Counters result{};
        // Always execute the last 1..4 ms directly, including any drain.
        while (at+step_ms < duration) {
            auto visit=visited.find(state);
            if (visit!=visited.end()) {
                Tick span=at-visit->second.first;
                Tick n=(duration-1-at)/span;
                if (n) {
                    if (span%align_ms) throw std::logic_error("Non-periodic row change");
                    for (std::size_t i=0;i<result.size();++i)
                        if (!peak_field(i)) result[i]+=(result[i]-visit->second.second[i])*n;
                    at+=span*n;
                    skipped+=span*n;
                    max_period_ms=std::max(max_period_ms,span);
                    continue;
                }
            } else visited.emplace(state,std::make_pair(at,result));
            auto edge=edges.find(state);
            if (edge==edges.end()) {
                if (edges.size()>=65000) throw std::runtime_error("Need a larger simulation cache");
                Run block(mhz,true,duration,offset);
                restore(block,state,at);
                block.b={};
                while (block.next_selection < (at+step_ms)*block.p.period) {
                    Tick first=*std::min_element(block.arrival.begin(),block.arrival.end());
                    Tick select=std::max(block.next_selection,first+1);
                    block.request(block.pick(select),select+1);
                }
                edge=edges.emplace(state,Edge{save(block,at+step_ms),block.b}).first;
            }
            const auto& e=edge->second;
            for (std::size_t i=0;i<result.size();++i)
                result[i]=peak_field(i)?std::max(result[i],e.counts[i]):result[i]+e.counts[i];
            at+=step_ms;
            state=e.next;
        }
        restore(q,state,at);
        q.b=result;
        q.b[18]=q.end;
        q.execute();
        longest_ms=std::max(longest_ms,Tick(visited.size())*step_ms);
        shortest_skip=std::min(shortest_skip,skipped);
        most_skip=std::max(most_skip,skipped);
        return q.b;
    }
};

int main(int argc, char **argv) {
    if (argc!=4) throw std::runtime_error("sustain DIRECT_100MS OUTPUT_30MIN TEST_VECTORS");
    std::ofstream direct(argv[1],std::ios::binary), result(argv[2],std::ios::binary);
    std::ofstream checks(argv[3],std::ios::binary);
    Simulator sim;
    auto compare = [&](Tick length,Tick phase,std::ofstream& dest) {
        Run q(mhz,true,length,phase);
        q.execute();
        auto cached=sim.run(length,phase);
        if (q.b!=cached) throw std::logic_error("Different direct and resumed counters");
        dest.write(reinterpret_cast<const char*>(q.b.data()),sizeof(Counters));
    };
    for (Tick phase : {-4,137,827}) compare(8192,phase,checks);
    std::cout<<"checked 8192 ms, most skipped "<<sim.most_skip<<" ms"<<std::endl;
    sim.shortest_skip=duration_ms;
    for (Tick phase=-4;phase<Timing(mhz).refresh;++phase) {
        compare(100,phase,direct);
        auto b=sim.run(duration_ms,phase);
        result.write(reinterpret_cast<const char*>(b.data()),sizeof(Counters));
        if ((phase+5)%128==0) std::cout<<phase+5<<" alignments, "<<sim.edges.size()<<" states"<<std::endl;
    }
    std::cout<<"unique_edges="<<sim.edges.size()<<" max_prefix_and_cycle_ms="<<sim.longest_ms
             <<" max_period_ms="<<sim.max_period_ms<<" min_skipped_ms="<<sim.shortest_skip<<std::endl;
    if (!direct || !result || !checks) throw std::runtime_error("Output error");
}
