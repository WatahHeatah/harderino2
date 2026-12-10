#include <mimalloc.h>
#include <QApplication>
#include <QBuffer>
#include <QByteArray>
#include <QImage>
#include <QImageReader>
#include <QImageWriter>
#include <QSslSocket>
#include <QSvgRenderer>
#include <QWidget>
#include <openssl/crypto.h>
#include <openssl/ssl.h>
#include <lua.h>
#include <lauxlib.h>
#include <ircconnection.h>
#include <malloc.h>
#include <windows.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>
using namespace Communi;

extern "C" __declspec(dllimport) void *coverageDllMalloc();
extern "C" __declspec(dllimport) void coverageDllFree(void *);
extern "C" __declspec(dllimport) void *coverageDllNew();
extern "C" __declspec(dllimport) void coverageDllDelete(void *);
extern "C" __declspec(dllimport) void *coverageDllEarly();

static void *early = std::malloc(128);
static std::atomic<bool> ok{true};
static void check(const char *label, void *ptr, bool expected)
{
    bool owned = ptr && mi_any_heap_contains(ptr);
    std::printf("%s: %s\n", label, owned ? "mimalloc" : "outside");
    if (owned != expected)
    {
        ok = false;
    }
}

int main(int argc, char **argv)
{
    std::printf("version=%d redirected=%d\n", mi_version(), mi_is_redirected());
    if (mi_version() != 30702 || !mi_is_redirected())
    {
        return 2;
    }
    check("exe pre-main", early, true);
    check("DLL pre-main", coverageDllEarly(), true);
    void *cross1 = coverageDllMalloc();
    void *cross2 = std::malloc(128);
    void *cpp = coverageDllNew();
    void *aligned = _aligned_malloc(128, 64);
    void *winHeap = HeapAlloc(GetProcessHeap(), 0, 128);
    check("cross-DLL malloc", cross1, true);
    check("executable malloc", cross2, true);
    check("DLL new", cpp, true);
    check("aligned CRT", aligned, true);
    check("Win32 HeapAlloc", winHeap, false);
    std::free(cross1);
    coverageDllFree(cross2);
    coverageDllDelete(cpp);
    _aligned_free(aligned);
    HeapFree(GetProcessHeap(), 0, winHeap);
    std::free(early);
    coverageDllFree(coverageDllEarly());

    QApplication app(argc, argv);
    QByteArray bytes(4096, 'x');
    check("QtCore QByteArray storage", bytes.data(), true);
    QImage image(64, 64, QImage::Format_ARGB32);
    image.fill(Qt::blue);
    check("QtGui image storage", image.bits(), true);
    QWidget widget;
    QSslSocket socket;
    QSvgRenderer svg(QByteArray("<svg xmlns='http://www.w3.org/2000/svg'/>"));
    std::printf("QtWidgets=%d QtNetwork=%d QtSvg=%d\n", widget.isWidgetType(),
                socket.supportsSsl(), svg.isValid());

    QByteArray webp;
    QBuffer buffer(&webp);
    buffer.open(QIODevice::ReadWrite);
    QImageWriter writer(&buffer, "webp");
    if (writer.write(image))
    {
        buffer.seek(0);
        QImageReader reader(&buffer, "webp");
        QImage decoded = reader.read();
        check("Qt WebP image storage", decoded.bits(), true);
    }
    else
    {
        std::puts("Qt WebP plugin unavailable");
        ok = false;
    }

    void *sslBuffer = OPENSSL_malloc(128);
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    check("OpenSSL allocation wrapper", sslBuffer, true);
    check("OpenSSL TLS context", ctx, true);
    OPENSSL_free(sslBuffer);
    SSL_CTX_free(ctx);
    lua_State *lua = luaL_newstate();
    check("Lua state", lua, true);
    lua_close(lua);
    IrcConnection irc;
    irc.setHost(QString(128, 'h'));
    QString host = irc.host();
    check("LibCommuni host string", host.data(), true);

    std::vector<std::thread> threads;
    for (int i = 0; i < 4; ++i)
    {
        threads.emplace_back([] {
            for (int j = 0; j < 5000; ++j)
            {
                void *ptr = std::malloc(128);
                if (!mi_any_heap_contains(ptr))
                {
                    ok = false;
                }
                std::free(ptr);
            }
        });
    }
    for (auto &thread : threads)
    {
        thread.join();
    }
    std::printf("result=%s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
