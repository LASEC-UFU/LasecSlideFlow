#include "dashboard_core_ipc.h"

#include <windows.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <map>
#include <memory>
#include <mutex>
#include <regex>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>

namespace {
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;

std::wstring ToWide(const std::string& value) {
  if (value.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                      value.data(), static_cast<int>(value.size()),
                                      nullptr, 0);
  if (size <= 0) throw std::runtime_error("Invalid UTF-8 argument.");
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
                      static_cast<int>(value.size()), wide.data(), size);
  return wide;
}

std::wstring QuoteArgument(const std::wstring& value) {
  std::wstring quoted = L"\"";
  unsigned int slashes = 0;
  for (wchar_t ch : value) {
    if (ch == L'\\') {
      ++slashes;
    } else if (ch == L'"') {
      quoted.append(slashes * 2 + 1, L'\\');
      quoted.push_back(ch);
      slashes = 0;
    } else {
      quoted.append(slashes, L'\\');
      slashes = 0;
      quoted.push_back(ch);
    }
  }
  quoted.append(slashes * 2, L'\\');
  quoted.push_back(L'"');
  return quoted;
}

std::string ErrorMessage(const char* operation) {
  return std::string(operation) + " failed (Windows error " +
         std::to_string(GetLastError()) + ").";
}

const flutter::EncodableMap* Arguments(const flutter::MethodCall<Value>& call) {
  return std::get_if<flutter::EncodableMap>(call.arguments());
}

std::string StringArgument(const flutter::EncodableMap* arguments,
                           const char* key) {
  if (!arguments) return {};
  const auto found = arguments->find(Value(key));
  if (found == arguments->end()) return {};
  const auto* value = std::get_if<std::string>(&found->second);
  return value ? *value : std::string{};
}
}  // namespace

struct DashboardCoreIpc::State {
  struct Session {
    HANDLE pipe = INVALID_HANDLE_VALUE;
    PROCESS_INFORMATION process{};
    std::string buffered;
    std::mutex io_mutex;
    std::atomic_bool closing{false};
  };

  std::mutex mutex;
  std::map<std::string, std::shared_ptr<Session>> sessions;

  ~State() {
    std::map<std::string, std::shared_ptr<Session>> pending;
    {
      std::lock_guard<std::mutex> lock(mutex);
      pending.swap(sessions);
    }
    for (const auto& entry : pending) Close(entry.second);
  }

  static void Close(const std::shared_ptr<Session>& session) {
    if (!session) return;
    session->closing.store(true);
    std::lock_guard<std::mutex> lock(session->io_mutex);
    if (session->pipe != INVALID_HANDLE_VALUE) {
      CloseHandle(session->pipe);
      session->pipe = INVALID_HANDLE_VALUE;
    }
    if (session->process.hProcess) {
      if (WaitForSingleObject(session->process.hProcess, 0) == WAIT_TIMEOUT) {
        TerminateProcess(session->process.hProcess, 1);
        WaitForSingleObject(session->process.hProcess, 3000);
      }
      CloseHandle(session->process.hThread);
      CloseHandle(session->process.hProcess);
      session->process = {};
    }
  }

  std::shared_ptr<Session> Find(const std::string& id) {
    std::lock_guard<std::mutex> lock(mutex);
    const auto found = sessions.find(id);
    return found == sessions.end() ? nullptr : found->second;
  }
};

DashboardCoreIpc::DashboardCoreIpc(flutter::BinaryMessenger* messenger)
    : state_(std::make_shared<State>()),
      channel_(std::make_unique<flutter::MethodChannel<Value>>(
          messenger, "lazec_slide_flow/dashboard_core",
          &flutter::StandardMethodCodec::GetInstance())) {
  const std::shared_ptr<State> state = state_;
  channel_->SetMethodCallHandler(
      [state](const flutter::MethodCall<Value>& call,
              std::unique_ptr<Result> result) mutable {
        auto shared_result = std::shared_ptr<Result>(result.release());
        const auto* args = Arguments(call);
        const std::string method = call.method_name();

        if (method == "open") {
          const std::string executable = StringArgument(args, "executablePath");
          const std::string pipe_name = StringArgument(args, "pipeName");
          if (executable.empty() ||
              !std::regex_match(pipe_name, std::regex("[A-Za-z0-9_-]{1,96}"))) {
            shared_result->Error("invalid_arguments", "Invalid Core executable or pipe name.");
            return;
          }
          std::thread([state, shared_result, executable, pipe_name]() {
            auto session = std::make_shared<State::Session>();
            try {
              const std::wstring executable_wide = ToWide(executable);
              const std::wstring pipe_wide = ToWide(pipe_name);
              const std::wstring pipe_path = L"\\\\.\\pipe\\" + pipe_wide;
              std::wstring command = QuoteArgument(executable_wide) +
                                     L" --pipe " + pipe_wide;
              std::wstring executable_directory = executable_wide;
              const size_t separator = executable_directory.find_last_of(L"\\/");
              if (separator != std::wstring::npos) {
                executable_directory.resize(separator);
              } else {
                executable_directory.clear();
              }
              STARTUPINFOW startup{};
              startup.cb = sizeof(startup);
              startup.dwFlags = STARTF_USESHOWWINDOW;
              startup.wShowWindow = SW_HIDE;
              PROCESS_INFORMATION process{};
              if (!CreateProcessW(executable_wide.c_str(), command.data(), nullptr,
                                  nullptr, FALSE, CREATE_NO_WINDOW, nullptr,
                                  executable_directory.empty() ? nullptr : executable_directory.c_str(),
                                  &startup, &process)) {
                throw std::runtime_error(ErrorMessage("CreateProcessW"));
              }
              session->process = process;

              const auto deadline = std::chrono::steady_clock::now() +
                                    std::chrono::seconds(30);
              while (std::chrono::steady_clock::now() < deadline) {
                if (WaitForSingleObject(process.hProcess, 0) != WAIT_TIMEOUT) {
                  throw std::runtime_error("LasecSimul Core exited before opening its IPC pipe.");
                }
                if (WaitNamedPipeW(pipe_path.c_str(), 250)) {
                  session->pipe = CreateFileW(pipe_path.c_str(),
                                              GENERIC_READ | GENERIC_WRITE, 0,
                                              nullptr, OPEN_EXISTING,
                                              FILE_ATTRIBUTE_NORMAL, nullptr);
                  if (session->pipe != INVALID_HANDLE_VALUE) break;
                }
                Sleep(100);
              }
              if (session->pipe == INVALID_HANDLE_VALUE) {
                throw std::runtime_error("Timed out connecting to the LasecSimul Core IPC pipe.");
              }
              {
                std::lock_guard<std::mutex> lock(state->mutex);
                if (state->sessions.count(pipe_name)) {
                  throw std::runtime_error("Dashboard Core session ID already exists.");
                }
                state->sessions.emplace(pipe_name, session);
              }
              shared_result->Success(Value(pipe_name));
            } catch (const std::exception& error) {
              State::Close(session);
              shared_result->Error("core_start_failed", error.what());
            }
          }).detach();
          return;
        }

        if (method == "exchange") {
          const std::string session_id = StringArgument(args, "sessionId");
          const std::string line = StringArgument(args, "line");
          auto session = state->Find(session_id);
          if (!session || line.empty() || line.size() > 1024 * 1024 ||
              line.find_first_of("\r\n") != std::string::npos) {
            shared_result->Error("invalid_request", "Invalid Core IPC request.");
            return;
          }
          std::thread([session, shared_result, line]() {
            try {
              std::lock_guard<std::mutex> lock(session->io_mutex);
              const std::string request = line + "\n";
              DWORD written = 0;
              if (!WriteFile(session->pipe, request.data(),
                             static_cast<DWORD>(request.size()), &written, nullptr) ||
                  written != request.size()) {
                throw std::runtime_error(ErrorMessage("WriteFile"));
              }
              const auto deadline = std::chrono::steady_clock::now() +
                                    std::chrono::seconds(120);
              char buffer[4096];
              while (std::chrono::steady_clock::now() < deadline) {
                if (session->closing.load()) {
                  throw std::runtime_error("Dashboard Core session is closing.");
                }
                const size_t newline = session->buffered.find('\n');
                if (newline != std::string::npos) {
                  std::string response = session->buffered.substr(0, newline);
                  session->buffered.erase(0, newline + 1);
                  shared_result->Success(Value(std::move(response)));
                  return;
                }
                DWORD available = 0;
                if (!PeekNamedPipe(session->pipe, nullptr, 0, nullptr, &available, nullptr)) {
                  throw std::runtime_error(ErrorMessage("PeekNamedPipe"));
                }
                if (available == 0) {
                  Sleep(4);
                  continue;
                }
                DWORD read = 0;
                if (!ReadFile(session->pipe, buffer,
                              static_cast<DWORD>(std::min<size_t>(sizeof(buffer), available)),
                              &read, nullptr) || read == 0) {
                  throw std::runtime_error(ErrorMessage("ReadFile"));
                }
                session->buffered.append(buffer, read);
                if (session->buffered.size() > 2 * 1024 * 1024) {
                  throw std::runtime_error("LasecSimul Core response exceeded the IPC limit.");
                }
              }
              throw std::runtime_error("Timed out waiting for a LasecSimul Core response.");
            } catch (const std::exception& error) {
              shared_result->Error("core_ipc_failed", error.what());
            }
          }).detach();
          return;
        }

        if (method == "read") {
          const std::string session_id = StringArgument(args, "sessionId");
          auto session = state->Find(session_id);
          if (!session) {
            shared_result->Error("invalid_session", "Dashboard Core session was not found.");
            return;
          }
          std::thread([session, shared_result]() {
            try {
              std::lock_guard<std::mutex> lock(session->io_mutex);
              const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(120);
              char buffer[4096];
              while (std::chrono::steady_clock::now() < deadline) {
                if (session->closing.load()) {
                  throw std::runtime_error("Dashboard Core session is closing.");
                }
                const size_t newline = session->buffered.find('\n');
                if (newline != std::string::npos) {
                  std::string response = session->buffered.substr(0, newline);
                  session->buffered.erase(0, newline + 1);
                  shared_result->Success(Value(std::move(response)));
                  return;
                }
                DWORD available = 0;
                if (!PeekNamedPipe(session->pipe, nullptr, 0, nullptr, &available, nullptr)) {
                  throw std::runtime_error(ErrorMessage("PeekNamedPipe"));
                }
                if (available == 0) { Sleep(4); continue; }
                DWORD read = 0;
                if (!ReadFile(session->pipe, buffer,
                              static_cast<DWORD>(std::min<size_t>(sizeof(buffer), available)),
                              &read, nullptr) || read == 0) {
                  throw std::runtime_error(ErrorMessage("ReadFile"));
                }
                session->buffered.append(buffer, read);
                if (session->buffered.size() > 2 * 1024 * 1024) {
                  throw std::runtime_error("LasecSimul Core response exceeded the IPC limit.");
                }
              }
              throw std::runtime_error("Timed out waiting for a LasecSimul Core response.");
            } catch (const std::exception& error) {
              shared_result->Error("core_ipc_failed", error.what());
            }
          }).detach();
          return;
        }

        if (method == "close") {
          const std::string session_id = StringArgument(args, "sessionId");
          std::shared_ptr<State::Session> session;
          {
            std::lock_guard<std::mutex> lock(state->mutex);
            const auto found = state->sessions.find(session_id);
            if (found != state->sessions.end()) {
              session = found->second;
              session->closing.store(true);
              state->sessions.erase(found);
            }
          }
          std::thread([session, shared_result]() {
            State::Close(session);
            shared_result->Success();
          }).detach();
          return;
        }

        shared_result->NotImplemented();
      });
}

DashboardCoreIpc::~DashboardCoreIpc() {
  // The handler is owned by the engine's BinaryMessenger and captures State.
  // Do not unregister it while FlutterEngine is already tearing down: its
  // messenger can be in the middle of destroying the same handler table.
  channel_.reset();
  state_.reset();
}
