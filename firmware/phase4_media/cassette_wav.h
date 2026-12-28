#pragma once

#include <Arduino.h>
#include <SD.h>
#include <cmath>

namespace CassetteWav {

inline uint16_t le16(const uint8_t *bytes) {
    return uint16_t(bytes[0]) | (uint16_t(bytes[1]) << 8);
}

inline uint32_t le32(const uint8_t *bytes) {
    return uint32_t(le16(bytes)) | (uint32_t(le16(bytes + 2)) << 16);
}

inline float sampleAt(const uint8_t *sample, uint16_t encoding, uint16_t sampleBytes) {
    if (sampleBytes == 2)
        return int16_t(le16(sample)) / 32768.0f;
    const uint32_t word = le32(sample);
    if (encoding == 1)
        return int32_t(word) / 2147483648.0f;
    float value;
    memcpy(&value, &word, sizeof value);
    return value;
}

inline const char *pack(File &file, uint8_t *packed, size_t capacity, uint16_t &words) {
    uint8_t header[16];
    words = 0;
    if (file.read(header, 12) != 12 || memcmp(header, "RIFF", 4) ||
        memcmp(header + 8, "WAVE", 4))
        return "expected RIFF/WAVE";
    const uint64_t physicalEnd = file.size();
    const uint32_t riffLength = le32(header + 4);
    // Audacity/SoX-style streaming exports may leave these lengths unfinalized.
    const bool streaming = riffLength == 0x7fff0024;
    if (!streaming && (riffLength < 4 || uint64_t(riffLength) + 8 > physicalEnd))
        return "invalid RIFF length";
    const uint64_t riffEnd = streaming ? physicalEnd : uint64_t(riffLength) + 8;

    uint16_t encoding = 0;
    uint16_t sampleBytes = 0;
    uint64_t dataStart = 0;
    uint64_t dataBytes = 0;
    while (file.position() + 8 <= riffEnd) {
        if (file.read(header, 8) != 8)
            return "cannot read WAV chunk";
        const uint64_t start = file.position();
        const uint32_t size = le32(header + 4);
        if (!memcmp(header, "fmt ", 4)) {
            if (size < 16 || start + size > riffEnd || file.read(header, 16) != 16)
                return "invalid WAV format chunk";
            encoding = le16(header);
            const uint16_t bits = le16(header + 14);
            sampleBytes = le16(header + 12);
            if (le16(header + 2) != 1 || le32(header + 4) != 22050 ||
                !((encoding == 1 && bits == 16 && sampleBytes == 2) ||
                  ((encoding == 1 || encoding == 3) && bits == 32 && sampleBytes == 4)))
                return "need mono 22050 Hz PCM16, PCM32 or float32";
        } else if (!memcmp(header, "data", 4)) {
            dataStart = start;
            dataBytes = streaming && size == 0x7fff0000 ? physicalEnd - start : size;
            if (start + dataBytes > riffEnd)
                return "truncated WAV data";
            break;
        }
        const uint64_t next = start + size + (size & 1);
        if (next > riffEnd || !file.seek(next))
            return "invalid WAV chunk size";
    }
    if (!encoding || !dataStart || !dataBytes || dataBytes % sampleBytes)
        return "missing or unaligned WAV samples";
    const uint64_t samples = dataBytes / sampleBytes;
    const uint64_t wordCount = (samples + 15) / 16;
    if (wordCount > capacity / 2 || wordCount > 32768)
        return "tape is too long";

    uint8_t block[1024];
    float peak = 0;
    float threshold = 0;
    bool level = true;
    for (unsigned pass = 0; pass < 2; ++pass) {
        if (!file.seek(dataStart))
            return "cannot seek to tape samples";
        uint64_t index = 0;
        for (uint64_t remaining = dataBytes; remaining;) {
            const size_t length = remaining < sizeof block ? remaining : sizeof block;
            if (file.read(block, length) != length)
                return "cannot read tape samples";
            for (size_t offset = 0; offset < length; offset += sampleBytes, ++index) {
                const float value = sampleAt(block + offset, encoding, sampleBytes);
                if (!std::isfinite(value))
                    return "WAV contains a non-finite sample";
                if (pass == 0) {
                    const float magnitude = std::fabs(value);
                    if (magnitude > peak)
                        peak = magnitude;
                } else {
                    if (value > threshold)
                        level = true;
                    else if (value < -threshold)
                        level = false;
                    const size_t byte = index / 8;
                    packed[byte] = uint8_t((packed[byte] << 1) | level);
                }
            }
            remaining -= length;
        }
        if (pass == 0) {
            if (peak < 0.001f)
                return "no usable cassette signal";
            threshold = peak * 0.07f;
            memset(packed, 0, wordCount * 2);
        }
    }
    for (uint64_t i = samples; i < wordCount * 16; ++i)
        packed[i / 8] = uint8_t((packed[i / 8] << 1) | level);
    words = uint16_t(wordCount);
    return nullptr;
}

}  // namespace CassetteWav
