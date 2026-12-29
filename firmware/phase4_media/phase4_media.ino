#include <Arduino.h>
#include <SD.h>
#include "cassette_wav.h"
#include "disk_image.h"
#ifdef TEENSY_SRAM_LOADER
#include "dock_jtag_usb.h"
#include "gowin_fs.h"
#include "gowin_jtag.h"
#endif

namespace {

constexpr uint8_t readyPin = 14;
constexpr uint8_t requestMagic = 0xa5;
constexpr uint8_t responseMagic = 0x5a;
constexpr uint8_t errorMagic = 0xe5;
constexpr uint8_t statusCommand = 1;
constexpr uint8_t mountedStatus = 1;
constexpr uint8_t mountFailed = 2;
constexpr uint8_t incompleteListing = 3;
constexpr uint8_t invalidCommand = 0x7f;
constexpr unsigned maxDepth = 8;
constexpr size_t maxPath = 512;

uint8_t mediaStatus = mountFailed;
uint32_t fileCount = 0;
uint32_t spiRequests = 0;
uint32_t spiReplies = 0;
uint32_t spiBadFrames = 0;
bool responseQueued = false;
bool sdMounted = false;
elapsedMillis responseAge;
elapsedMillis tapeAge;
DMAMEM uint8_t tape[65536];
uint16_t tapeWords = 0;
bool tapePending = false;
bool tapeReserved = false;
DiskImage disk;
#ifdef TEENSY_SRAM_LOADER
DockJtagUsb dockJtag;
GowinJtag<DockJtagUsb> sramLoader(dockJtag);

void reportFpga(bool load) {
    if (!dockJtag) {
        Serial.println("FPGA ERROR Dock USB-JTAG is not connected to the Teensy host port");
        return;
    }
    uint32_t status = 0, idcode = 0, usercode = 0;
    if (!load) {
        if (dockJtag.initialize() && sramLoader.probe(idcode, status))
            Serial.printf("FPGA ID=%08lX STATUS=%08lX\n", idcode, status);
        else
            Serial.println("FPGA ERROR cannot start USB-JTAG or probe the FPGA");
        return;
    }

    File image = SD.open("/PHASE5.FS", FILE_READ);
    if (!image || image.isDirectory()) {
        Serial.println("FPGA ERROR cannot open /PHASE5.FS");
        return;
    }
    GowinFs<File> bitstream(image);
    if (!bitstream.inspect()) {
        Serial.println("FPGA ERROR invalid or unsupported GW2A-18 bitstream");
        return;
    }
    Serial.printf("FPGA FILE /PHASE5.FS bytes=%lu checksum=%04X\n",
                  bitstream.size, bitstream.checksum);
    if (!dockJtag.initialize()) {
        Serial.println("FPGA ERROR cannot start Dock USB-JTAG");
        return;
    }
    const char *error = sramLoader.load(bitstream, status, usercode);
    if (error)
        Serial.printf("FPGA ERROR %s STATUS=%08lX\n", error, status);
    else
        Serial.printf("FPGA SRAM DONE STATUS=%08lX USERCODE=%08lX\n", status, usercode);
}
#endif

void selectTape(const char *path) {
    if (tapeReserved || tapePending) {
        Serial.println("TAPE ERROR playback already queued");
        return;
    }
    tapeWords = 0;
    File file = SD.open(path, FILE_READ);
    if (!file || file.isDirectory()) {
        Serial.println("TAPE ERROR cannot open WAV");
        return;
    }
    const char *error = CassetteWav::pack(file, tape, sizeof tape, tapeWords);
    file.close();
    if (error)
        Serial.printf("TAPE ERROR %s\n", error);
    else
        Serial.printf("TAPE LOADED %s words=%u\n", path, tapeWords);
}

uint16_t tapeCommand(uint8_t command, uint8_t argument, bool &ok) {
    ok = true;
    if (command == 0x10)
        return tapePending;
    if (command == 0x11 && (tapePending || tapeReserved)) {
        tapePending = false;
        tapeReserved = true;
        tapeAge = 0;
        return tapeWords;
    }
    if (command == 0x12) {
        tapeReserved = false;
        return 0;
    }
    if (command & 0x80) {
        const uint16_t index = (uint16_t(command & 0x7f) << 8) | argument;
        if (tapeReserved && index < tapeWords) {
            tapeAge = 0;
            return uint16_t(tape[2 * index]) << 8 | tape[2 * index + 1];
        }
    }
    ok = false;
    return invalidCommand;
}

bool enumerate(File &directory, char *path, size_t length, unsigned depth, bool print) {
    bool complete = true;
    for (File entry = directory.openNextFile(FILE_READ); entry;
         entry = directory.openNextFile(FILE_READ)) {
        const char *name = entry.name();
        const size_t nameLength = strlen(name);
        if (length + nameLength + 2 > maxPath) {
            complete = false;
            if (print) Serial.println("SKIP path exceeds buffer");
            entry.close();
            continue;
        }

        memcpy(path + length, name, nameLength + 1);
        if (entry.isDirectory()) {
            if (print) Serial.printf("DIR\t%s\n", path);
            if (depth >= maxDepth) {
                complete = false;
                if (print) Serial.println("SKIP directory nesting exceeds limit");
            } else {
                const size_t end = length + nameLength;
                path[end] = '/';
                path[end + 1] = '\0';
                if (!enumerate(entry, path, end + 1, depth + 1, print))
                    complete = false;
            }
        } else {
            ++fileCount;
            if (print) Serial.printf("FILE\t%llu\t%s\n", (unsigned long long)entry.size(), path);
        }
        entry.close();
    }
    path[length] = '\0';
    return complete;
}

void inventory(bool print) {
    fileCount = 0;
    if (print) Serial.println("SD INVENTORY BEGIN");
    if (!sdMounted) {
        mediaStatus = mountFailed;
        if (print) Serial.println("ERROR built-in microSD mount failed");
    } else {
        File root = SD.open("/", FILE_READ);
        if (!root || !root.isDirectory()) {
            mediaStatus = incompleteListing;
            if (print) Serial.println("ERROR cannot open SD root");
        } else {
            char path[maxPath] = "/";
            mediaStatus = enumerate(root, path, 1, 0, print) ? mountedStatus : incompleteListing;
            root.close();
            if (print)
                Serial.printf("SUMMARY status=%u files=%lu volume_bytes=%llu\n", mediaStatus,
                              (unsigned long)fileCount, (unsigned long long)SD.totalSize());
        }
    }
    if (print) Serial.println("SD INVENTORY END");
}

void beginSpi() {
    CCM_CCGR1 |= CCM_CCGR1_LPSPI4(CCM_CCGR_ON);
    LPSPI4_CR = LPSPI_CR_RST;
    LPSPI4_CR = 0;
    // LPSPI4: default pin configuration, SDO is output on pin 11,
    // SDI is input on pin 12, PCS0 is pin 10, SCK is pin 13.
    IOMUXC_LPSPI4_PCS0_SELECT_INPUT = 0;
    IOMUXC_LPSPI4_SDI_SELECT_INPUT = 0;
    IOMUXC_LPSPI4_SDO_SELECT_INPUT = 0;
    IOMUXC_LPSPI4_SCK_SELECT_INPUT = 0;
    IOMUXC_SW_PAD_CTL_PAD_GPIO_B0_00 = IOMUXC_PAD_HYS | IOMUXC_PAD_PKE |
                                        IOMUXC_PAD_PUE | IOMUXC_PAD_PUS(2);
    IOMUXC_SW_PAD_CTL_PAD_GPIO_B0_01 = IOMUXC_PAD_HYS;
    IOMUXC_SW_PAD_CTL_PAD_GPIO_B0_02 = IOMUXC_PAD_DSE(3);
    IOMUXC_SW_PAD_CTL_PAD_GPIO_B0_03 = IOMUXC_PAD_HYS;
    IOMUXC_SW_MUX_CTL_PAD_GPIO_B0_00 = 3;
    IOMUXC_SW_MUX_CTL_PAD_GPIO_B0_01 = 3;
    IOMUXC_SW_MUX_CTL_PAD_GPIO_B0_02 = 3;
    IOMUXC_SW_MUX_CTL_PAD_GPIO_B0_03 = 3;
    LPSPI4_IER = 0;
    LPSPI4_DER = 0;
    LPSPI4_FCR = 0;
    LPSPI4_CFGR0 = 0;
    LPSPI4_CFGR1 = 0;
    LPSPI4_CR = LPSPI_CR_MEN;
    LPSPI4_SR = 0x3f00;
    LPSPI4_TCR = LPSPI_TCR_FRAMESZ(31);  // Mode 0, MSB first, PCS0 active low.
    LPSPI4_TDR = 0;
}

void serviceSpi() {
    const uint32_t flags = LPSPI4_SR;
    if ((flags & LPSPI_SR_FCF) && (flags & LPSPI_SR_RDF)) {
        const uint32_t word = LPSPI4_RDR;
        LPSPI4_SR = 0x3f00;
        if (responseQueued) {
            digitalWriteFast(readyPin, LOW);
            responseQueued = false;
            if (word == 0) ++spiReplies;
            else ++spiBadFrames;
            LPSPI4_TDR = 0;
        } else if (word >> 24 == requestMagic) {
            ++spiRequests;
            const uint8_t command = word >> 16;
            const uint8_t sequence = word >> 8;
            const uint8_t files = fileCount > 255 ? 255 : fileCount;
            bool ok = true;
            uint16_t payload;
            if (command == statusCommand)
                payload = (uint16_t(mediaStatus) << 8) | files;
            else if (command >= 0x20 && command < 0x50)
                payload = disk.command(command, uint8_t(word), ok);
            else
                payload = tapeCommand(command, uint8_t(word), ok);
            LPSPI4_TDR = (uint32_t(ok ? responseMagic : errorMagic) << 24)
                         | (uint32_t(sequence) << 16) | payload;
            responseAge = 0;
            responseQueued = true;
            digitalWriteFast(readyPin, HIGH);
        } else {
            ++spiBadFrames;
            LPSPI4_TDR = 0;
        }
    } else if (!(flags & LPSPI_SR_MBF) &&
               ((responseQueued && responseAge > 1500) ||
                (flags & (LPSPI_SR_REF | LPSPI_SR_TEF)))) {
        // Discard a stale response or recover from a malformed transfer.
        digitalWriteFast(readyPin, LOW);
        responseQueued = false;
        ++spiBadFrames;
        beginSpi();
    }
}

}  // namespace

void setup() {
    pinMode(readyPin, OUTPUT);
    digitalWriteFast(readyPin, LOW);
    Serial.begin(115200);
    sdMounted = SD.begin(BUILTIN_SDCARD);
    inventory(false);
    beginSpi();
#ifdef TEENSY_SRAM_LOADER
    dockJtag.begin();
#endif
}

void loop() {
#ifdef TEENSY_SRAM_LOADER
    USBHost::Task();
#endif
    serviceSpi();
    if (tapeReserved && tapeAge > 2000)
        tapeReserved = false;
    if (Serial.available()) {
        const char key = Serial.read();
        static char path[maxPath];
        static size_t used;
        static char pathCommand;
        static bool truncated;
        if (pathCommand) {
            if (key == '\r' || key == '\n') {
                path[used] = 0;
                if (pathCommand == 'M') {
                    if (truncated || used == 0)
                        Serial.println("TAPE ERROR invalid path");
                    else
                        selectTape(path);
                } else if (truncated || used == 0) {
                    Serial.println("DISK ERROR invalid path");
                } else if (disk.mount(path, pathCommand == 'W')) {
                    const uint16_t geometry = disk.geometry();
                    Serial.printf("DISK MOUNTED %s tracks=%u sectors=%u mode=%s\n", path,
                                  (geometry >> 8) & 127, geometry & 15,
                                  geometry & 0x8000 ? "rw" : "ro");
                } else {
                    Serial.println("DISK ERROR cannot open a supported raw image");
                }
                pathCommand = 0;
            } else if (key != ' ' || used != 0) {
                if (used + 1 < sizeof path)
                    path[used++] = key;
                else
                    truncated = true;
            }
            return;
        }
        switch (key) {
#ifdef TEENSY_SRAM_LOADER
            case 'v': case 'V':
                reportFpga(false);
                break;
            case 'g': case 'G':
                reportFpga(true);
                break;
#endif
            case 'l': case 'L':
                inventory(true);
                break;
            case 'r': case 'R':
                disk.eject();
                sdMounted = SD.begin(BUILTIN_SDCARD);
                inventory(true);
                break;
            case 'p': case 'P':
                Serial.printf("SD status=%u files=%lu SPI requests=%lu replies=%lu bad=%lu\n",
                              mediaStatus, (unsigned long)fileCount, (unsigned long)spiRequests,
                              (unsigned long)spiReplies, (unsigned long)spiBadFrames);
                break;
            case 'm': case 'M':
            case 'i': case 'I':
            case 'w': case 'W':
                used = 0;
                truncated = false;
                pathCommand = key >= 'a' && key <= 'z' ? key - 'a' + 'A' : key;
                break;
            case 'j': case 'J':
                disk.eject();
                Serial.println("DISK EJECTED");
                break;
            case 'a': case 'A':
                if (tapeWords && !tapeReserved) {
                    tapePending = true;
                    Serial.println("TAPE QUEUED");
                } else {
                    Serial.println("TAPE ERROR no tape selected or transfer active");
                }
                break;
            case 'x': case 'X':
                tapePending = false;
                Serial.println("TAPE QUEUE CLEARED");
                break;
        }
    }
}
