// SPDX-FileCopyrightText: 2016 Contributors to Chatterino <https://chatterino.com>
//
// SPDX-License-Identifier: MIT

#include "BrowserExtension.hpp"
#include "common/Args.hpp"
#include "common/Env.hpp"
#include "common/Modes.hpp"
#include "common/network/TlsPreferences.hpp"
#include "common/QLogging.hpp"
#include "common/Version.hpp"
#include "providers/IvrApi.hpp"
#include "providers/NetworkConfigurationProvider.hpp"
#include "providers/twitch/api/Helix.hpp"
#include "RunGui.hpp"
#include "singletons/CrashHandler.hpp"
#include "singletons/FileLogger.hpp"
#include "singletons/Paths.hpp"
#include "singletons/Settings.hpp"
#include "singletons/Updates.hpp"
#include "util/AttachToConsole.hpp"
#include "util/IpcQueue.hpp"

#ifdef Q_OS_MACOS
#    include "util/MacOsHelpers.h"
#endif

#include <QApplication>
#include <QCommandLineParser>
#include <QMessageBox>
#include <QSslSocket>
#include <QStringList>
#ifdef Q_OS_WIN
#    include <shobjidl_core.h>
#    include <windows.h>
#    ifdef CHATTERINO_HARDENED_MIMALLOC
#        include <mimalloc.h>
#    endif
#endif

#include <cstdio>
#include <cwchar>
#include <iostream>
#include <iterator>
#include <memory>

using namespace chatterino;

#ifdef Q_OS_WIN
namespace {

bool acgStartupError(const wchar_t *stage, DWORD error, DWORD flags)
{
    wchar_t message[512]{};
    std::swprintf(
        message, std::size(message),
        L"Chatterino could not enable strict Windows Arbitrary Code Guard.\n\n"
        L"Stage: %ls\nPolicy flags: 0x%08lX\nWin32 error: %lu\n\n"
        L"Chatterino will close instead of running without this mitigation.",
        stage, flags, error);
    OutputDebugStringW(message);
    std::fwprintf(stderr, L"%ls\n", message);
    MessageBoxW(nullptr, message, L"Chatterino startup security",
                MB_OK | MB_ICONERROR);
    return false;
}

bool enableStrictAcg()
{
    PROCESS_MITIGATION_DYNAMIC_CODE_POLICY current{};
    if (!GetProcessMitigationPolicy(GetCurrentProcess(),
                                    ProcessDynamicCodePolicy, &current,
                                    sizeof(current)))
    {
        return acgStartupError(L"Read existing policy", GetLastError(), 0);
    }

    constexpr DWORD STRICT_ACG = 0x00000001;
    if (current.Flags == STRICT_ACG)
    {
        return true;  // Already enforced by the process launcher.
    }
    if (current.AllowThreadOptOut || current.AllowRemoteDowngrade)
    {
        return acgStartupError(L"Incompatible existing policy", 0,
                               current.Flags);
    }

    PROCESS_MITIGATION_DYNAMIC_CODE_POLICY requested{};
    requested.ProhibitDynamicCode = 1;
    if (!SetProcessMitigationPolicy(ProcessDynamicCodePolicy, &requested,
                                    sizeof(requested)))
    {
        return acgStartupError(L"SetProcessMitigationPolicy", GetLastError(),
                               current.Flags);
    }

    PROCESS_MITIGATION_DYNAMIC_CODE_POLICY effective{};
    if (!GetProcessMitigationPolicy(GetCurrentProcess(),
                                    ProcessDynamicCodePolicy, &effective,
                                    sizeof(effective)))
    {
        return acgStartupError(L"Verify effective policy", GetLastError(),
                               current.Flags);
    }
    if (effective.Flags != STRICT_ACG)
    {
        return acgStartupError(L"Unexpected effective policy", 0,
                               effective.Flags);
    }
    return true;
}

}  // namespace
#endif

int main(int argc, char **argv)
{
#ifdef Q_OS_WIN
    if (!enableStrictAcg())
    {
        return 1;
    }
    // Qt's regular-expression JIT is incompatible with Windows ACG.
    qputenv("QT_ENABLE_REGEXP_JIT", "0");
#endif
#ifdef CHATTERINO_HARDENED_MIMALLOC
    if (mi_version() != 30702 || !mi_is_redirected())
    {
        constexpr auto message = "Secure mimalloc CRT redirection failed. "
                                 "Harderino will not start.\n";
        std::fputs(message, stderr);
        OutputDebugStringA(message);
        MessageBoxW(nullptr,
                    L"Secure mimalloc CRT redirection failed. Harderino will "
                    L"not start.",
                    L"Harderino allocator initialization",
                    MB_OK | MB_ICONERROR);
        return 1;
    }
#endif
    QApplication a(argc, argv);
    tls::configureQtClientPreferences();

    QCoreApplication::setApplicationName("chatterino");
    QCoreApplication::setApplicationVersion(CHATTERINO_VERSION);
    QCoreApplication::setOrganizationDomain("chatterino.com");
    // On some Linux distros such as NixOS, Qt's automatic setting of the desktop file name
    // leads to a wrong desktop file name ("com.chatterino." instead of "com.chatterino.chatterino"),
    // which further leads to GNOME not being able to match the window to the desktop file,
    // so it shows up without any name or icon.
    QGuiApplication::setDesktopFileName("com.chatterino.chatterino");
#ifdef Q_OS_WIN
    SetCurrentProcessExplicitAppUserModelID(
        Version::instance().appUserModelID().c_str());
#endif

    const Args args(a);
    const Modes modes(args);
    std::unique_ptr<Paths> paths;

    // Optional logger override that logs to a file
    FileLogger logger;

    try
    {
        paths = std::make_unique<Paths>(args, modes);
    }
    catch (std::runtime_error &error)
    {
        QMessageBox box;
        if (modes.isPortable)
        {
            auto errorMessage =
                error.what() +
                QStringLiteral(
                    "\n\nInfo: Portable mode requires the application to "
                    "be in a writeable location. If you don't want "
                    "portable mode reinstall the application. "
                    "https://chatterino.com.");
            std::cerr << errorMessage.toLocal8Bit().constData() << '\n';
            std::cerr.flush();
            box.setText(errorMessage);
        }
        else
        {
            box.setText(error.what());
        }
        box.exec();
        return 1;
    }
    ipc::initPaths(paths.get());

#ifdef CHATTERINO_WITH_CRASHPAD
    const auto crashpadHandler = installCrashHandler(args, *paths);
#endif

    // run in gui mode or browser extension host mode
    if (args.shouldRunBrowserExtensionHost)
    {
#ifdef Q_OS_MACOS
        ::chatterinoSetMacOsActivationPolicyProhibited();
#endif
        runBrowserExtensionHost();
    }
    else if (args.printVersion)
    {
        attachToConsole();

        auto version = Version::instance();
        auto versionMessage =
            QString("%1 (commit %2%3)")
                .arg(version.fullVersion())
                .arg(version.commitHash())
                .arg(version.isNightly() ? ", " + version.dateOfBuild() : "");
        std::cout << versionMessage.toLocal8Bit().constData() << '\n';
        std::cout.flush();
    }
    else
    {
        if (args.verbose)
        {
            attachToConsole();
        }

        qCInfo(chatterinoApp).noquote()
            << "Chatterino Qt SSL library build version:"
            << QSslSocket::sslLibraryBuildVersionString();
        qCInfo(chatterinoApp).noquote()
            << "Chatterino Qt SSL library version:"
            << QSslSocket::sslLibraryVersionString();
        qCInfo(chatterinoApp).noquote()
            << "Chatterino Qt SSL active backend:"
            << QSslSocket::activeBackend() << "of"
            << QSslSocket::availableBackends().join(", ");
#if QT_VERSION >= QT_VERSION_CHECK(6, 7, 0)
        qCInfo(chatterinoApp) << "Chatterino Qt SSL active backend features:"
                              << QSslSocket::supportedFeatures();
#endif
        qCInfo(chatterinoApp) << "Chatterino Qt SSL active backend protocols:"
                              << QSslSocket::supportedProtocols();

        Settings settings(modes, args, paths->settingsDirectory);

        Updates updates(modes, *paths, settings);

        NetworkConfigurationProvider::applyFromEnv(Env::get());

        IvrApi::initialize();
        Helix::initialize();

        runGui(a, modes, *paths, settings, args, updates);
    }
    return 0;
}
