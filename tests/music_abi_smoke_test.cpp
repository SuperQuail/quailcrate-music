#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include "../include/quailcrate_plugin.h"
#include "../native/json.hpp"

#include <algorithm>
#include <cstring>
#include <filesystem>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <utility>

using music::Json;

namespace {

constexpr uint32_t max_message_size = 4 * 1024 * 1024;

struct TestDataDir {
    std::filesystem::path path = std::filesystem::temp_directory_path() /
        ("quailcrate-music-abi-" + std::to_string(GetCurrentProcessId()));

    TestDataDir() {
        if (!std::filesystem::create_directory(path)) {
            throw std::runtime_error("test data directory already exists");
        }
    }

    ~TestDataDir() {
        std::error_code ignored;
        std::filesystem::remove_all(path, ignored);
    }
};

struct LibraryDeleter {
    void operator()(HMODULE module) const { FreeLibrary(module); }
};

template <typename Function>
Function resolve_export(HMODULE module, const char* name) {
    const auto address = GetProcAddress(module, name);
    if (!address) throw std::runtime_error(std::string("missing DLL export ") + name);
    // Win32 returns an untyped function pointer. Copy its representation into the ABI type.
    Function function;
    static_assert(sizeof(function) == sizeof(address));
    std::memcpy(&function, &address, sizeof(function));
    return function;
}

int32_t host_notify(const uint8_t* message, uint32_t length) {
    if (!message || length == 0 || length > max_message_size) return 1;
    try {
        Json notification;
        return Json::parse(reinterpret_cast<const char*>(message), length, notification) &&
            notification.is_object() && !notification.str("type").empty() ? 0 : 1;
    } catch (...) {
        return 1;
    }
}

Json invoke(decltype(&quailcrate_invoke) call, decltype(&quailcrate_free) release,
            const std::string& op, Json payload = Json::object()) {
    const std::string request_id = "smoke-" + op;
    Json request = Json::object();
    request["requestId"] = request_id;
    request["op"] = op;
    request["payload"] = std::move(payload);
    const auto body = request.dump();

    uint8_t* raw = nullptr;
    uint32_t length = 0;
    const auto code = call(reinterpret_cast<const uint8_t*>(body.data()),
                           static_cast<uint32_t>(body.size()), &raw, &length);
    const std::unique_ptr<uint8_t, decltype(release)> response(raw, release);
    if (code != 0 || !response || length == 0 || length > max_message_size) {
        throw std::runtime_error(op + " returned an invalid ABI response (code " + std::to_string(code) + ")");
    }
    Json envelope;
    if (!Json::parse(reinterpret_cast<const char*>(response.get()), length, envelope) ||
        envelope.str("requestId") != request_id || !envelope.boolean("ok") ||
        !envelope.get("data").is_object()) {
        throw std::runtime_error(op + " returned an invalid response envelope");
    }
    return envelope.get("data");
}

bool includes_id(const Json& items, const char* id) {
    const auto& values = items.as_array();
    return std::any_of(values.begin(), values.end(), [id](const Json& item) { return item.str("id") == id; });
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    if (argc != 2) {
        std::cerr << "Usage: music_abi_smoke_test <music.dll>\n";
        return 1;
    }
    try {
        const TestDataDir data;
        if (!SetEnvironmentVariableW(L"QUAILCRATE_PLUGIN_DATA_DIR", data.path.c_str())) {
            throw std::runtime_error("could not configure test data directory");
        }
        const auto path = std::filesystem::absolute(argv[1]);
        const std::unique_ptr<std::remove_pointer_t<HMODULE>, LibraryDeleter> library(
            LoadLibraryExW(path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS));
        if (!library) throw std::runtime_error("LoadLibraryExW failed (error " + std::to_string(GetLastError()) + ")");

        const auto abi_version = resolve_export<decltype(&quailcrate_abi_version)>(library.get(), "quailcrate_abi_version");
        const auto bind = resolve_export<decltype(&quailcrate_bind_host)>(library.get(), "quailcrate_bind_host");
        const auto call = resolve_export<decltype(&quailcrate_invoke)>(library.get(), "quailcrate_invoke");
        const auto release = resolve_export<decltype(&quailcrate_free)>(library.get(), "quailcrate_free");
        if (abi_version() != QUAILCRATE_ABI_VERSION_2) throw std::runtime_error("music.dll did not report ABI v2");
        bind(host_notify);

        Json payload = Json::object();
        payload["locale"] = "en-US";
        payload["state"] = Json::object();
        const auto registrations = invoke(call, release, "init", payload);
        if (!includes_id(registrations.get("appTabs"), "library") ||
            !includes_id(registrations.get("widgets"), "mini-player") ||
            !includes_id(registrations.get("commands"), "play_pause") ||
            !includes_id(registrations.get("tray"), "music_play")) {
            throw std::runtime_error("init did not register the music library, mini player, commands, and tray entries");
        }

        auto widget_payload = payload;
        widget_payload["widgetId"] = "mini-player";
        widget_payload["widgetType"] = "mini-player";
        const auto widget = invoke(call, release, "widget_state", std::move(widget_payload));
        if (widget.get("view").i64("uiVersion") != 2 || !widget.get("view").get("root").is_object()) {
            throw std::runtime_error("widget_state did not return a v2 view tree");
        }

        payload["tabId"] = "library";
        const auto tab = invoke(call, release, "tab_state", std::move(payload));
        if (!tab.get("pageState").get("playlists").is_array() || !tab.get("pageState").get("playback").is_object()) {
            throw std::runtime_error("tab_state did not return the music library snapshot");
        }

        invoke(call, release, "stop");
        std::cout << "Music DLL ABI v2 lifecycle passed.\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
