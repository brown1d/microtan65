#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

// Single-device GW2A JTAG programming over an FTDI-style MPSSE bridge.
// Gowin TN653 and openFPGALoader v1.2.0 describe this SRAM sequence.
template<class Bridge> class GowinJtag {
public:
    explicit GowinJtag(Bridge &bridge) : bridge(bridge) {}

    bool probe(uint32_t &idcode, uint32_t &status) {
        return move(0x1f, 6) && reg(0x11, idcode) && reg(0x41, status);
    }

    bool bootFlash() {
        return move(0x1f, 6) && instruction(0x3a) && instruction(0x3c) && instruction(0x02);
    }

    template<class Image> const char *load(Image &image, uint32_t &status, uint32_t &usercode) {
        uint32_t idcode;
        if (!probe(idcode, status))
            return "cannot read JTAG registers";
        if ((idcode & 0x0fffffff) != 0x0000081b)
            return "expected a single GW2A-18 device on the JTAG chain";
        if (!instruction(0x15) || !poll(0x80, 0x80, status))
            return "FPGA did not enter configuration mode";
        if (!instruction(0x05) || !instruction(0x02) || !poll(0x20, 0x20, status))
            return "FPGA did not erase configuration SRAM";
        if (!instruction(0x09) || !instruction(0x02) ||
            !instruction(0x3a) || !instruction(0x02) || !poll(0x80, 0, status))
            return "FPGA did not leave erase mode";

        // Stay in Shift-DR through every file record. Exit on the final data bit.
        if (!instruction(0x15) || !instruction(0x12) ||
            !instruction(0x17) || !move(1, 3))
            return "cannot open configuration data register";
        uint32_t remaining = image.size;
        while (remaining) {
            const int length = image.next();
            if (length <= 0 || uint32_t(length) > remaining)
                return "bitstream changed or became unreadable during transfer";
            remaining -= length;
            if (!shift(image.record, length, remaining == 0))
                return "configuration data transfer failed";
        }

        const uint8_t checksum[4] = {uint8_t(image.checksum), uint8_t(image.checksum >> 8), 0, 0};
        if (!instruction(0x0a) || !move(1, 3) || !shift(checksum, sizeof checksum, true) ||
            !instruction(0x08) || !instruction(0x3a) || !instruction(0x02))
            return "cannot finish SRAM programming";
        if (!reg(0x41, status) || !reg(0x13, usercode))
            return "cannot verify final FPGA status";
        if (!(status & 0x2000) || (status & 0x0f))
            return "FPGA did not report a successful configuration";
        return nullptr;
    }

private:
    bool move(uint8_t pattern, uint8_t bits, bool tdi = false) {
        const uint8_t command[] = {0x4b, uint8_t(bits - 1), uint8_t(pattern | (tdi ? 0x80 : 0))};
        return bridge.write(command, sizeof command);
    }

    bool instruction(uint8_t opcode) {
        // Idle -> Select-DR -> Select-IR -> Capture-IR -> Shift-IR.
        const uint8_t firstSeven[] = {0x1b, 6, uint8_t(opcode & 0x7f)};
        return move(3, 4) && bridge.write(firstSeven, sizeof firstSeven) &&
               move(3, 3, opcode & 0x80) && move(0, 6);
    }

    bool reg(uint8_t opcode, uint32_t &value) {
        // Shift 31 bits in place, then read the last while leaving Shift-DR.
        const uint8_t read[] = {
            0x39, 2, 0, 0xff, 0xff, 0xff,
            0x3b, 6, 0xff,
            0x6b, 0, 0x81,
            0x4b, 1, 0x01,
            0x87
        };
        uint8_t bytes[5];
        if (!instruction(opcode) || !move(1, 3) ||
            !bridge.write(read, sizeof read) || !bridge.read(bytes, sizeof bytes))
            return false;
        value = uint32_t(bytes[0]) | (uint32_t(bytes[1]) << 8) | (uint32_t(bytes[2]) << 16) |
                (uint32_t(bytes[3] >> 1) << 24) | (uint32_t(bytes[4] >> 7) << 31);
        return true;
    }

    bool poll(uint32_t mask, uint32_t expected, uint32_t &status) {
        for (unsigned i = 0; i < 80; ++i) {
            if (!reg(0x41, status))
                return false;
            if ((status & mask) == expected)
                return true;
        }
        return false;
    }

    bool shift(const uint8_t *bytes, size_t length, bool finish) {
        uint8_t packet[243];
        size_t whole = length - (finish ? 1 : 0);
        while (whole) {
            const size_t count = whole > sizeof packet - 3 ? sizeof packet - 3 : whole;
            packet[0] = 0x19;
            packet[1] = count - 1;
            packet[2] = 0;
            memcpy(packet + 3, bytes, count);
            if (!bridge.write(packet, count + 3))
                return false;
            whole -= count;
            bytes += count;
        }
        if (!finish)
            return true;
        const uint8_t tail[] = {0x1b, 6, uint8_t(*bytes & 0x7f)};
        return bridge.write(tail, sizeof tail) && move(3, 3, *bytes & 0x80);
    }

    Bridge &bridge;
};
