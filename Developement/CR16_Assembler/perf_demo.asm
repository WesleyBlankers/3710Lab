// Continuously sample the controller into R12.
// BCOND displacement is relative to the branch instruction's address.
main:
    PERF
    BCOND UC, -1
