#include <QBuffer>
#include <QByteArray>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFile>
#include <QImage>
#include <QImageReader>
#include <QImageWriter>
#ifdef USE_MIMALLOC
#    include <mimalloc.h>
#endif
#include <cstdio>
#include <atomic>
#include <cstdlib>
#include <thread>
#include <vector>

int main(int argc, char **argv)
{
#ifdef USE_MIMALLOC
    if (mi_version() != 30702 || !mi_is_redirected())
    {
        return 2;
    }
#endif
    if (argc != 2)
    {
        return 3;
    }
    QCoreApplication app(argc, argv);
    QImage image(320, 180, QImage::Format_ARGB32);
    for (int y = 0; y < image.height(); ++y)
    {
        for (int x = 0; x < image.width(); ++x)
        {
            image.setPixelColor(x, y, QColor((x * 7) % 256, (y * 13) % 256, (x + y) % 256));
        }
    }
    volatile unsigned checksum = 0;
    for (const char *format : {"png", "webp"})
    {
        QByteArray encoded;
        QBuffer out(&encoded);
        out.open(QIODevice::WriteOnly);
        QImageWriter writer(&out, format);
        if (!writer.write(image))
        {
            return 4;
        }
        QElapsedTimer timer;
        timer.start();
        for (int i = 0; i < 300; ++i)
        {
            QBuffer in(&encoded);
            in.open(QIODevice::ReadOnly);
            QImageReader reader(&in, format);
            QImage decoded = reader.read();
            if (decoded.isNull())
            {
                return 5;
            }
            checksum += decoded.pixel(0, 0);
        }
        std::printf("%s_ms=%lld\n", format, static_cast<long long>(timer.elapsed()));
    }
    QFile gif(argv[1]);
    if (!gif.open(QIODevice::ReadOnly))
    {
        return 6;
    }
    QByteArray frames = gif.readAll();
    QElapsedTimer timer;
    timer.start();
    unsigned count = 0;
    for (int i = 0; i < 100; ++i)
    {
        QBuffer in(&frames);
        in.open(QIODevice::ReadOnly);
        QImageReader reader(&in, "gif");
        for (int frame = 0; frame < 16; ++frame)
        {
            QImage decoded = reader.read();
            if (decoded.isNull())
            {
                break;
            }
            checksum += decoded.pixel(0, 0);
            ++count;
            if (!reader.jumpToNextImage())
            {
                break;
            }
        }
    }
    if (count < 100)
    {
        return 7;
    }
    auto gifMs = timer.elapsed();
    std::atomic<unsigned long long> allocationChecksum{0};
    QElapsedTimer allocationTimer;
    allocationTimer.start();
    std::vector<std::thread> threads;
    for (int thread = 0; thread < 4; ++thread)
    {
        threads.emplace_back([&allocationChecksum] {
            for (int i = 0; i < 100000; ++i)
            {
                void *raw = std::malloc(256);
                if (!raw)
                {
                    std::abort();
                }
                volatile unsigned char *bytes = static_cast<volatile unsigned char *>(raw);
                bytes[0] = static_cast<unsigned char>(i);
                bytes[255] = static_cast<unsigned char>(i >> 2);
                allocationChecksum.fetch_add(bytes[0] + bytes[255], std::memory_order_relaxed);
                std::free(raw);
            }
        });
    }
    for (auto &thread : threads)
    {
        thread.join();
    }
    std::printf("alloc_ms=%lld allocation_checksum=%llu\n",
                static_cast<long long>(allocationTimer.elapsed()), allocationChecksum.load());
    std::printf("gif_ms=%lld frames=%u checksum=%u\n", static_cast<long long>(gifMs), count, checksum);
    return 0;
}
