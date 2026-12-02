#include "provider_keyring.h"

#include <windows.h>
#include <wincred.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <string_view>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;

const std::string* StringArgument(const EncodableMap& args, const char* name) {
  const auto it = args.find(EncodableValue(name));
  return it == args.end() ? nullptr : std::get_if<std::string>(&it->second);
}

bool ValidSlot(std::string_view slot) {
  constexpr std::string_view prefix = "transcription-";
  if (slot.substr(0, prefix.size()) == prefix) slot.remove_prefix(prefix.size());
  return slot.size() == 32 &&
         slot.find_first_not_of("0123456789abcdef") == std::string_view::npos;
}

void ReportError(Result& result, DWORD error, bool writing = false) {
  if (error == ERROR_ACCESS_DENIED || error == ERROR_ACCOUNT_LOCKED_OUT) {
    result.Error("locked");
  } else if (writing && error != ERROR_NO_SUCH_LOGON_SESSION &&
             error != ERROR_INVALID_PARAMETER) {
    result.Error("write_unconfirmed");
  } else {
    result.Error("unavailable");
  }
}

void HandleCall(const flutter::MethodCall<EncodableValue>& call,
                std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  if (method != "read" && method != "remove" && method != "write") {
    result->NotImplemented();
    return;
  }
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  const auto* id = args ? StringArgument(*args, "id") : nullptr;
  if (!id || !ValidSlot(*id)) {
    result->Error("unavailable");
    return;
  }
  std::wstring target = L"org.agp.notebook/provider_keyring/";
  target.append(id->begin(), id->end());
  if (method == "write") {
    const auto* key = StringArgument(*args, "key");
    if (!key || key->empty() || key->size() > CRED_MAX_CREDENTIAL_BLOB_SIZE) {
      result->Error("unavailable");
      return;
    }
    CREDENTIALW credential{};
    credential.Type = CRED_TYPE_GENERIC;
    credential.TargetName = target.data();
    credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
    credential.CredentialBlobSize = static_cast<DWORD>(key->size());
    credential.CredentialBlob =
        reinterpret_cast<BYTE*>(const_cast<char*>(key->data()));
    if (CredWriteW(&credential, 0)) {
      result->Success();
    } else {
      ReportError(*result, GetLastError(), true);
    }
    return;
  }
  if (method == "remove") {
    if (CredDeleteW(target.c_str(), CRED_TYPE_GENERIC, 0)) {
      result->Success();
    } else {
      const auto error = GetLastError();
      if (error == ERROR_NOT_FOUND) result->Success();
      else ReportError(*result, error);
    }
    return;
  }
  PCREDENTIALW credential = nullptr;
  if (!CredReadW(target.c_str(), CRED_TYPE_GENERIC, 0, &credential)) {
    const auto error = GetLastError();
    if (error == ERROR_NOT_FOUND) result->Error("missing");
    else ReportError(*result, error);
    return;
  }
  if (credential->CredentialBlobSize == 0) {
    result->Error("missing");
  } else {
    const auto* bytes = reinterpret_cast<const char*>(credential->CredentialBlob);
    result->Success(EncodableValue(std::string(bytes, credential->CredentialBlobSize)));
    SecureZeroMemory(credential->CredentialBlob, credential->CredentialBlobSize);
  }
  CredFree(credential);
}
}  // namespace

void RegisterProviderKeyring(flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<EncodableValue> channel(
      messenger, "org.agp.notebook/provider_keyring",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler(HandleCall);
}
