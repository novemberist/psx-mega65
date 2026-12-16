// Retain the logical order of 72,100 long reads but advance thirty of them
// at each synthetic line. No row, request size or arbiter weight is changed.
#include <functional>
#include "arrival_model.hpp"

constexpr Tick length_ms=100;
constexpr Tick long_rate=721;
constexpr Tick lines=1440;
constexpr Tick packets=30;
constexpr Tick requests=length_ms*long_rate;

struct Plan {
    std::array<Tick,requests+1> release, last;
    std::array<Tick,lines+1> line;
    std::array<Tick,length_ms+1> at_ms;
    bool grouped;

    Plan(int mhz,bool group) : grouped(group) {
        const Tick period=1000*mhz;
        last.fill(-1);
        for (Tick i=0;i<requests;++i) release[i]=(i*period+long_rate-1)/long_rate;
        release[requests]=infinity;
        if (grouped) {
            for (Tick i=0;i<lines;++i) {
                Tick first=(i*requests+lines-1)/lines;
                line[i]=i*length_ms*period/lines;
                last[first+packets-1]=i;
                for (Tick j=0;j<packets;++j) {
                    if (release[first+j]<line[i]+j) throw std::logic_error("Delayed packet");
                    release[first+j]=line[i]+j;
                }
            }
            line[lines]=length_ms*period;
        }
        if (release[0] || release[requests-1]>=length_ms*period ||
            std::adjacent_find(release.begin(),release.end(),std::greater_equal<Tick>())!=release.end())
            throw std::logic_error("Out-of-order offers on stream input");
        for (Tick i=0;i<=length_ms;++i) {
            at_ms[i]=std::lower_bound(release.begin(),release.end(),i*period)-release.begin();
        }
    }
};

int main(int argc, char **argv) {
    if (argc!=6) throw std::runtime_error("Need MHz, CPU rate, grouped flag, output, calendar");
    int mhz=std::stoi(argv[1]);
    bool fast_cpu=std::stoi(argv[2])==48;
    bool group=std::stoi(argv[3])==1;
    Plan plan(mhz,group);
    std::ofstream out(argv[4],std::ios::binary);
    std::ofstream calendar(argv[5],std::ios::binary);
    calendar.write(reinterpret_cast<const char*>(plan.release.data()),requests*sizeof(Tick));
    for (Tick phase=-4;phase<Timing(mhz).refresh;++phase) {
        Run r(mhz,fast_cpu,length_ms,phase);
        r.release=plan.release.data();
        r.at_ms=plan.at_ms.data();
        r.last=plan.last.data();
        r.line=plan.line.data();
        r.execute();
        if (group) {
            if (r.completed!=lines) throw std::logic_error("Incomplete group");
            auto &delay=r.delay;
            std::sort(delay.begin(),delay.end());
            r.b[1]=r.completed; r.b[2]=r.delay_sum;
            r.b[3]=delay[(lines+1)/2 - 1];
            r.b[4]=delay[(99*lines+99)/100 - 1];
            r.b[5]=delay.back();
            r.b[6]=r.late; r.b[7]=r.overrun;
        }
        out.write(reinterpret_cast<const char*>(r.b.data()),sizeof(Counters));
    }
    if (!out || !calendar) throw std::runtime_error("Write error");
}
