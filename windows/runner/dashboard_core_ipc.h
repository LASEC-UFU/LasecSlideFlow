#ifndef RUNNER_DASHBOARD_CORE_IPC_H_
#define RUNNER_DASHBOARD_CORE_IPC_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

class DashboardCoreIpc : public flutter::Plugin {
 public:
  explicit DashboardCoreIpc(flutter::BinaryMessenger* messenger);
  ~DashboardCoreIpc();

 private:
  struct State;
  std::shared_ptr<State> state_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_DASHBOARD_CORE_IPC_H_
