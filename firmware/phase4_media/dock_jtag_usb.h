#pragma once

#include <USBHost_t36.h>

// USB host driver for the Dock debugger's FT2232-compatible MPSSE channel A.
class DockJtagUsb : public USBDriver {
public:
    void begin() {
        contribute_Pipes(pipes, 2);
        contribute_Transfers(transfers, 8);
        driver_ready_for_device(this);
        USBHost::begin();
    }

    bool initialize() {
        const uint8_t setup[] = {
            0x8a, 0x97, 0x8d,       // 60 MHz base, no adaptive or three-phase clocks
            0x86, 29, 0,            // 1 MHz TCK
            0x80, 0x08, 0x0b,       // TCK low, TMS high; TDO input
            0x85                    // disable internal loopback
        };
        const uint8_t sync[] = {0xaa, 0x87};
        uint8_t response[2];
        return request(0, 0) && request(9, 2) && request(11, 0) &&
               request(0, 1) && request(0, 2) && request(11, 0x0200) &&
               write(setup, sizeof setup) && write(sync, sizeof sync) &&
               read(response, sizeof response) && response[0] == 0xfa && response[1] == 0xaa;
    }

    bool write(const uint8_t *data, size_t length) {
        if (!device || failed || length > sizeof tx)
            return false;
        memcpy(tx, data, length);
        return bulk(out, tx, length);
    }

    bool read(uint8_t *destination, size_t length) {
        const elapsedMillis age;
        while (length && age < timeout) {
            if (!bulk(in, rx, inPacketSize) || actual < 2 || actual - 2 > length)
                return false;
            // Every FTDI USB IN packet begins with two modem/line status bytes.
            const size_t payload = actual - 2;
            memcpy(destination, rx + 2, payload);
            destination += payload;
            length -= payload;
        }
        return !length;
    }

private:
    static constexpr unsigned timeout = 1500;

    bool claim(Device_t *candidate, int type, const uint8_t *data, uint32_t length) override {
        if (candidate->idVendor != 0x0403 || candidate->idProduct != 0x6010 ||
            type != 1 || length < 9 || data[1] != 4 || data[2] != 0 || data[3] != 0)
            return false;
        uint8_t epOut = 0, epIn = 0;
        uint16_t outSize = 0;
        inPacketSize = 0;
        for (unsigned i = data[0]; i + 2 <= length && data[i] >= 2 && i + data[i] <= length; i += data[i]) {
            const uint8_t *descriptor = data + i;
            if (descriptor[1] == 4)
                break;
            if (descriptor[1] != 5 || descriptor[0] < 7 || (descriptor[3] & 3) != 2)
                continue;
            const uint16_t packetSize = descriptor[4] | (descriptor[5] << 8);
            if (descriptor[2] & 0x80) {
                epIn = descriptor[2] & 15;
                inPacketSize = packetSize;
            } else {
                epOut = descriptor[2] & 15;
                outSize = packetSize;
            }
        }
        if (!epIn || !epOut || inPacketSize < 2 || inPacketSize > sizeof rx || !outSize)
            return false;
        out = new_Pipe(candidate, 2, epOut, 0, outSize);
        in = new_Pipe(candidate, 2, epIn, 1, inPacketSize);
        if (!out || !in)
            return false;
        out->callback_function = in->callback_function = complete;
        out->error_callback_function = in->error_callback_function = transferError;
        failed = false;
        return true;
    }

    void disconnect() override {
        in = out = nullptr;
        failed = true;
        pending = false;
    }

    static void complete(const Transfer_t *transfer) {
        auto *driver = static_cast<DockJtagUsb *>(transfer->driver);
        if (transfer->qtd.token & 0x7c) {
            driver->failed = true;
        } else {
            driver->actual = transfer->length - ((transfer->qtd.token >> 16) & 0x7fff);
        }
        driver->pending = false;
    }

    static void transferError(const Transfer_t *transfer) {
        auto *driver = static_cast<DockJtagUsb *>(transfer->driver);
        driver->failed = true;
        driver->pending = false;
    }

    void control(const Transfer_t *transfer) override {
        if (transfer->setup.bmRequestType == 0x40 && pending)
            complete(transfer);
    }

    bool await() {
        const elapsedMillis age;
        while (pending && age < timeout)
            USBHost::Task();
        // A timed-out transfer may still own a DMA buffer. Require reconnect.
        if (pending)
            failed = true;
        return device && !failed && !pending;
    }

    bool request(uint8_t operation, uint16_t value) {
        if (!device || failed || pending)
            return false;
        setup_t setup;
        mk_setup(setup, 0x40, operation, value, 1, 0);
        pending = true;
        if (!queue_Control_Transfer(device, &setup, nullptr, this)) {
            pending = false;
            return false;
        }
        return await();
    }

    bool bulk(Pipe_t *pipe, uint8_t *buffer, size_t length) {
        if (!device || !pipe || failed || pending)
            return false;
        actual = 0;
        pending = true;
        if (!queue_Data_Transfer(pipe, buffer, length, this)) {
            pending = false;
            return false;
        }
        return await() && (pipe == in || actual == length);
    }

    Pipe_t *in = nullptr, *out = nullptr;
    uint16_t inPacketSize = 0;
    volatile uint32_t actual = 0;
    volatile bool pending = false, failed = false;
    alignas(32) Pipe_t pipes[2];
    alignas(32) Transfer_t transfers[8];
    alignas(32) uint8_t rx[512], tx[512];
};
