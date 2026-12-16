// Build with the direct (non-periodic) event model produced by quotas.py.
#include "priority_model.hpp"

// mode 0 keeps the ordinary synthetic M/S rates for cross-checks against
// earlier Verilator archives. mode 1 takes only the case 11 arrival rates.
int main(int argc, char **argv) {
    if (argc != 10)
        throw std::invalid_argument("quotas MHZ QUOTA MODE STRESS CPU SHORT STREAM DRAW DEST");
    int mhz = std::stoi(argv[1]);
    quota = std::stoi(argv[2]);
    int mode = std::stoi(argv[3]);
    bool stress = std::stoi(argv[4]) != 0;
    Four rates{};
    for (int i=0; i<4; ++i) rates[i]=std::stoi(argv[5+i]);
    if ((mhz != 100 && mhz != 110) || quota < 0 || quota > 15 || (mode != 0 && mode != 1))
        throw std::invalid_argument("Unexpected clock, CPU quota or test");
    std::ofstream out(argv[9],std::ios::binary);
    for (Tick offset=-4; offset<Timing(mhz).refresh; ++offset) {
        Run model(mhz,stress,10,offset);
        if (mode == 0 && rates != model.rate)
            throw std::logic_error("Reference traffic mismatch");
        if (mode == 1) model.rate = rates;
        model.execute();
        out.write(reinterpret_cast<const char*>(model.b.data()),sizeof(Counters));
    }
    out.close();
    if (!out) throw std::runtime_error("Output failed");
}
