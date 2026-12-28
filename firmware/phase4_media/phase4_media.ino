#include <Arduino.h>
#include <SD.h>

namespace {

constexpr uint8_t readyPin = 14;
constexpr uint8_t requestMagic = 0xa5;
constexpr uint8_t responseMagic = 0x5a;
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
            const uint8_t status = command == statusCommand ? mediaStatus : invalidCommand;
            const uint8_t files = fileCount > 255 ? 255 : fileCount;
            LPSPI4_TDR = (uint32_t(responseMagic) << 24) | (uint32_t(sequence) << 16)
                         | (uint32_t(status) << 8) | files;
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
}

void loop() {
    serviceSpi();
    if (Serial.available()) {
        switch (Serial.read()) {
            case 'l': case 'L':
                inventory(true);
                break;
            case 'r': case 'R':
                sdMounted = SD.begin(BUILTIN_SDCARD);
                inventory(true);
                break;
            case 'p': case 'P':
                Serial.printf("SD status=%u files=%lu SPI requests=%lu replies=%lu bad=%lu\n",
                              mediaStatus, (unsigned long)fileCount, (unsigned long)spiRequests,
                              (unsigned long)spiReplies, (unsigned long)spiBadFrames);
                break;
        }
    }
}
