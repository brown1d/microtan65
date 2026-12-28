#pragma once

#include <SD.h>

// Raw, single-sided track-major images with 256-byte sectors.
class DiskImage {
public:
    void eject() {
        file.close();
        tracks = 0;
        sectors = 0;
        writable = false;
        reading = false;
        writing = false;
    }

    bool mount(const char *path, bool allowWrites) {
        eject();
        file = SD.sdfs.open(path, allowWrites ? O_RDWR : O_RDONLY);
        if (!file || !file.isFile()) {
            eject();
            return false;
        }
        for (uint8_t candidateTracks : {35, 40, 80}) {
            for (uint8_t candidateSectors : {9, 10}) {
                if (file.fileSize() == uint32_t(candidateTracks) * candidateSectors * sizeof buffer) {
                    tracks = candidateTracks;
                    sectors = candidateSectors;
                    writable = allowWrites;
                    return true;
                }
            }
        }
        eject();
        return false;
    }

    uint16_t geometry() const {
        return (uint16_t(writable) << 15) | (uint16_t(tracks) << 8) | sectors;
    }

    uint16_t command(uint8_t operation, uint8_t argument, bool &ok) {
        ok = true;
        if (operation == 0x38)
            return geometry();
        if ((operation & 0xf0) == 0x20 || (operation & 0xf0) == 0x40) {
            reading = false;
            writing = false;
            const uint16_t lba = uint16_t(operation & 15) << 8 | argument;
            if (lba < uint16_t(tracks) * sectors) {
                offset = uint32_t(lba) * sizeof buffer;
                if (operation & 0x40) {
                    writing = writable;
                    received = 0;
                    ok = writing;
                } else {
                    reading = file.seekSet(offset) && file.read(buffer, sizeof buffer) == sizeof buffer;
                    ok = reading;
                }
                return 0;
            }
        } else if (operation == 0x30 && reading && argument < sizeof buffer / 2) {
            return uint16_t(buffer[2 * argument]) << 8 | buffer[2 * argument + 1];
        } else if (operation == 0x35 && writing && received < sizeof buffer) {
            buffer[received++] = argument;
            return 0;
        } else if (operation == 0x36) {
            ok = writing && received == sizeof buffer && file.seekSet(offset) &&
                 file.write(buffer, sizeof buffer) == sizeof buffer && file.sync();
            writing = false;
            return 0;
        }
        ok = false;
        return 0;
    }

private:
    FsFile file;
    uint8_t buffer[256];
    uint8_t tracks = 0, sectors = 0;
    bool writable = false, reading = false, writing = false;
    uint16_t received = 0;
    uint32_t offset = 0;
};
