#include "../runner/visual_file_chooser_protocol.h"

#include <cassert>
#include <string>
#include <utility>
#include <vector>

void CheckFileChooserSetup(bool page_enabled, bool intercept_enabled) {
  std::vector<std::pair<std::wstring, std::wstring>> commands;
  std::vector<bool> results;
  std::function<void(bool)> pending;
  agp::InterceptVisualFileChooser(
      [&](const wchar_t* method, const wchar_t* params,
          std::function<void(bool)> complete) {
        commands.emplace_back(method, params);
        pending = std::move(complete);
      },
      [&](bool ready) { results.push_back(ready); });

  assert(commands.size() == 1);
  assert(commands[0].first == L"Page.enable");
  assert(commands[0].second == L"{}");
  assert(results.empty());
  auto enable_completed = std::move(pending);
  enable_completed(page_enabled);

  if (!page_enabled) {
    assert(commands.size() == 1);
    assert(results == std::vector<bool>{false});
    return;
  }

  assert(commands.size() == 2);
  assert(commands[1].first == L"Page.setInterceptFileChooserDialog");
  assert(commands[1].second == LR"({"enabled":true})");
  assert(results.empty());
  pending(intercept_enabled);
  assert(results == std::vector<bool>{intercept_enabled});
}

int main() {
  CheckFileChooserSetup(true, true);
  CheckFileChooserSetup(false, false);
  CheckFileChooserSetup(true, false);
}
