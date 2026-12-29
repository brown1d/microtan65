#pragma once

#include <SD.h>
#include <strings.h>

class BootMenu {
public:
    enum class State { Browse, Pending, Loading, Error };

    uint16_t begin(bool mounted) {
        scan(mounted);
        return version;
    }

    uint16_t revision() const { return version; }

    uint16_t word(uint8_t index) const {
        return (uint16_t(screen[2 * index]) << 8) | screen[2 * index + 1];
    }

    bool key(uint8_t key, bool hostConnected, bool mounted) {
        if (state == State::Loading || state == State::Pending)
            return false;
        if (key == 'R' || key == 'r') {
            state = State::Browse;
            scan(mounted);
        } else if (count) {
            if (key == 0x10 || key == 'W' || key == 'w') {
                selected = selected ? selected - 1 : count - 1;
                state = State::Browse;
                notice = nullptr;
            } else if (key == 0x0e || key == 'S' || key == 's') {
                selected = (selected + 1) % count;
                state = State::Browse;
                notice = nullptr;
            } else if (key == '\r' || key == '\n') {
                if (hostConnected) {
                    state = State::Pending;
                    age = 0;
                } else {
                    error("CONNECT DOCK TO TEENSY HOST");
                    return true;
                }
            } else {
                return false;
            }
            draw();
        }
        return true;
    }

    bool ready() const { return state == State::Pending && age >= 220; }

    const char *take() {
        state = State::Loading;
        return files[selected];
    }

    void error(const char *message) {
        state = State::Error;
        notice = message;
        draw();
    }

private:
    void scan(bool mounted) {
        const char *previousError = state == State::Error ? notice : nullptr;
        selected = count = 0;
        limited = false;
        state = State::Browse;
        notice = nullptr;
        File root = mounted ? SD.open("/", FILE_READ) : File();
        if (!root) {
            error("INSERT SD CARD THEN PRESS R");
            return;
        }
        for (File entry = root.openNextFile(); entry; entry = root.openNextFile()) {
            const char *name = entry.name();
            const size_t length = strlen(name);
            if (!entry.isDirectory() && name[0] != '.' && length > 3 && length < sizeof files[0] &&
                strcasecmp(name + length - 3, ".FS") == 0) {
                if (count < maxFiles)
                    memcpy(files[count++], name, length + 1);
                else
                    limited = true;
            }
            entry.close();
        }
        root.close();
        qsort(files, count, sizeof files[0], compareNames);
        if (previousError)
            error(previousError);
        else
            draw();
    }

    static int compareNames(const void *first, const void *second) {
        return strcasecmp(static_cast<const char *>(first), static_cast<const char *>(second));
    }

    void put(unsigned row, unsigned column, const char *text, bool selectedRow = false) {
        for (; *text && column < 32; ++text, ++column) {
            const uint8_t ch = *text;
            screen[row * 32 + column] = (ch >= 32 && ch <= 126 ? ch : '?') |
                                        (selectedRow ? 0x80 : 0);
        }
    }

    void draw() {
        memset(screen, ' ', sizeof screen);
        put(0, 0, "SELECT A CORE");
        put(2, 0, "MICROSD BITSTREAMS");
        if (count) {
            const unsigned page = selected / pageSize;
            for (unsigned line = 0; line < pageSize && page * pageSize + line < count; ++line) {
                const unsigned index = page * pageSize + line;
                const unsigned row = 4 + line;
                const bool current = index == selected;
                if (current) {
                    memset(screen + 32 * row, 0xa0, 32);
                    put(row, 0, ">", true);
                }
                put(row, 2, files[index], current);
                if (strlen(files[index]) > 30)
                    put(row, 26, "...FS", current);
            }
            char footer[48];
            snprintf(footer, sizeof footer, "PAGE %u/%u   %u%s FILES",
                     page + 1, (count + pageSize - 1) / pageSize, count, limited ? "+" : "");
            put(13, 0, footer);
        } else if (state != State::Error) {
            put(5, 0, "NO .FS FILES IN SD CARD ROOT");
        }
        if (state == State::Pending || state == State::Loading)
            put(14, 0, "LOADING FPGA...");
        else if (notice)
            put(14, 0, notice);
        put(15, 0, "UP/DOWN   ENTER LOAD   R SCAN");
        ++version;
    }

    static constexpr unsigned pageSize = 8;
    static constexpr unsigned maxFiles = 64;
    char files[maxFiles][256];
    uint8_t screen[512];
    uint16_t version = 0;
    unsigned count = 0, selected = 0;
    bool limited = false;
    State state = State::Browse;
    elapsedMillis age;
    const char *notice = nullptr;
};
