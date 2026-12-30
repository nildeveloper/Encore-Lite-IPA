#pragma once
#include <cstddef>
#include "bytes.h"

// Instructions that came with later processors. Apps for iOS 26 are built for an A12 or A13, those for iOS 16 to 18 for an A10 or A11, and none of
// them asks first. A phone that does not know one ends the app there.
struct Processor {
    bool crc = true;        // CRC32B ... CRC32CX: A10
    bool atomics = true;    // CAS, CASP, SWP, LDADD ...: A11
    bool rcpc = true;       // LDAPR: A12
    bool rcpc2 = true;      // LDAPUR, STLUR: A13
    bool complete() const { return crc && atomics && rcpc && rcpc2; }
};
struct Fitted { size_t replaced = 0, left = 0; };       // `left`: too far from the new segment, or no room in the header for it

// Has a program do without what `has` says is missing. LDAPR becomes LDAR in its place, which orders memory more strictly. All others become a
// branch to a few instructions of our own that do the same and return: in a segment before __LINKEDIT, which nothing refers to by address.
Fitted encore_fit_processor(Bytes &d, const Processor &has);
