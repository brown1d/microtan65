#pragma once

#include <stddef.h>
#include <stdint.h>

// The uncompressed GW2A .fs format used by this project's Gowin builds.
// Each record is ASCII bits in transmission order, followed by a newline.
template<class Input> class GowinFs {
public:
    explicit GowinFs(Input &input) : input(input) {}

    bool inspect() {
        if (!rewind())
            return false;
        size = 0;
        checksum = 0;
        uint32_t idcode = 0;
        uint16_t remainingFrames = 0;
        uint8_t trailer = 0;
        bool haveOptions = false;
        bool header = true;
        while (true) {
            const int length = next();
            if (length < 0)
                return false;
            if (!length)
                break;
            size += length;
            if (header) {
                const uint8_t key = reverse(record[0]) & 0x7f;
                if (key == 0x06 && length == 8)
                    idcode = word(4);
                if (key == 0x10 && length == 8) {
                    // Reject compression or a bitstream that bypasses DONE.
                    if (word(4) & 0x3000)
                        return false;
                    haveOptions = true;
                }
                if (key == 0x3b && length == 4) {
                    const uint32_t value = word(0);
                    remainingFrames = static_cast<uint16_t>(value);
                    if (remainingFrames > 1342)
                        remainingFrames = 1342;
                    trailer = value & 0x800000 ? 8 : 6;
                    header = false;
                }
            } else if (remainingFrames) {
                const int payload = length - trailer;
                if (payload < 0 || payload % 2)
                    return false;
                for (int i = 0; i < payload; i += 2)
                    checksum += uint16_t(reverse(record[i])) << 8 | reverse(record[i + 1]);
                --remainingFrames;
            }
        }
        return !header && haveOptions && (idcode & 0x0fffffff) == 0x0000081b &&
               !remainingFrames && size > 0 && rewind();
    }

    // Return packed bytes with their first transmitted bit in bit 0.
    // Zero denotes end of file and -1 denotes a malformed or oversized record.
    int next() {
        unsigned bytes = 0, bits = 0;
        uint8_t packed = 0;
        bool comment = false;
        for (;;) {
            const int c = read();
            if (c < 0 || c == '\n') {
                if (bits)
                    return -1;
                if (bytes || c < 0)
                    return bytes;
                comment = false;
            } else if (!comment && c != '\r') {
                if (c == '/' && !bytes && !bits) {
                    comment = true;
                } else {
                    if ((c != '0' && c != '1') || bytes == sizeof record)
                        return -1;
                    packed |= (c == '1') << bits++;
                    if (bits == 8) {
                        record[bytes++] = packed;
                        bits = 0;
                        packed = 0;
                    }
                }
            }
        }
    }

    uint8_t record[1024];
    uint32_t size = 0;
    uint16_t checksum = 0;

private:
    bool rewind() {
        cursor = count = 0;
        return input.seek(0);
    }

    int read() {
        if (cursor == count) {
            const int result = input.read(block, sizeof block);
            if (result <= 0)
                return -1;
            cursor = 0;
            count = result;
        }
        return block[cursor++];
    }

    static uint8_t reverse(uint8_t value) {
        value = (value >> 4) | (value << 4);
        value = ((value & 0xcc) >> 2) | ((value & 0x33) << 2);
        return ((value & 0xaa) >> 1) | ((value & 0x55) << 1);
    }

    uint32_t word(unsigned offset) const {
        uint32_t value = 0;
        for (unsigned i = 0; i < 4; ++i)
            value = (value << 8) | reverse(record[offset + i]);
        return value;
    }

    Input &input;
    uint8_t block[4096];
    unsigned cursor = 0, count = 0;
};
