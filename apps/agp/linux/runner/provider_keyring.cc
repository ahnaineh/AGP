#include "provider_keyring.h"

#include <libsecret/secret.h>

#include <cstring>
#include <memory>

namespace {

constexpr char kChannel[] = "org.agp.notebook/provider_keyring";
constexpr SecretSchema kSchema = {
    "org.agp.notebook.ProviderKey", SECRET_SCHEMA_NONE,
    {{"slot", SECRET_SCHEMA_ATTRIBUTE_STRING}, {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING}},
    0, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};

struct Request {
  enum Operation { kRead, kWrite, kRemove };
  Operation operation;
  FlMethodCall* call;
  gchar* id;
  SecretValue* key;
  guint deadline;

  ~Request() {
    g_source_remove(deadline);
    g_object_unref(call);
    g_free(id);
    if (key != nullptr) secret_value_unref(key);
  }
};

enum Result { kOk, kLocked, kUnavailable, kMissing, kWriteUnconfirmed };

Result service_error(GError* error) {
  return g_error_matches(error, SECRET_ERROR, SECRET_ERROR_IS_LOCKED)
             ? kLocked
             : kUnavailable;
}

Result write_key(SecretService* service, GHashTable* attributes,
                 SecretValue* key, GCancellable* cancellable) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(SecretCollection) collection = secret_collection_for_alias_sync(
      service, "default", SECRET_COLLECTION_NONE, cancellable, &error);
  if (collection == nullptr) return service_error(error);
  if (secret_collection_get_locked(collection)) return kLocked;
  g_autoptr(SecretCollection) session = secret_collection_for_alias_sync(
      service, "session", SECRET_COLLECTION_NONE, cancellable, &error);
  if (error != nullptr ||
      (session != nullptr &&
       g_str_equal(g_dbus_proxy_get_object_path(G_DBUS_PROXY(session)),
                   g_dbus_proxy_get_object_path(G_DBUS_PROXY(collection))))) {
    return kUnavailable;
  }

  g_autoptr(SecretItem) item = secret_item_create_sync(
      collection, &kSchema, attributes, "Yari provider API key", key,
      SECRET_ITEM_CREATE_REPLACE, cancellable, &error);
  // The service could have accepted the item before a connection failure.
  return item == nullptr ? kWriteUnconfirmed : kOk;
}

Result read_key(GList* matches, GCancellable* cancellable, SecretValue** key) {
  if (matches == nullptr) return kMissing;
  if (matches->next != nullptr) return kUnavailable;
  auto* item = SECRET_ITEM(matches->data);
  if (secret_item_get_locked(item)) return kLocked;
  g_autoptr(GError) error = nullptr;
  if (!secret_item_load_secret_sync(item, cancellable, &error)) {
    return service_error(error);
  }
  *key = secret_item_get_secret(item);
  if (*key == nullptr) return kMissing;
  return kOk;
}

Result remove_keys(GList* matches, GCancellable* cancellable) {
  for (auto* match = matches; match != nullptr; match = match->next) {
    auto* item = SECRET_ITEM(match->data);
    if (secret_item_get_locked(item)) return kLocked;
    g_autoptr(GError) error = nullptr;
    if (!secret_item_delete_sync(item, cancellable, &error)) {
      return service_error(error);
    }
  }
  return kOk;
}

struct Reply {
  Result status;
  SecretValue* key;

  ~Reply() {
    if (key != nullptr) secret_value_unref(key);
  }
};

void reply(GTask* task, Result status, SecretValue* key = nullptr) {
  g_task_return_pointer(task, new Reply{status, key}, [](gpointer data) {
    delete static_cast<Reply*>(data);
  });
}

void run_request(GTask* task, gpointer, gpointer data, GCancellable* cancellable) {
  const auto* request = static_cast<Request*>(data);
  g_autoptr(GError) error = nullptr;
  // A fresh proxy observes the current desktop service and lock state on retry.
  g_autoptr(SecretService) service = secret_service_open_sync(
      SECRET_TYPE_SERVICE, nullptr, SECRET_SERVICE_NONE, cancellable, &error);
  if (service == nullptr) {
    reply(task, service_error(error));
    return;
  }

  g_autoptr(GHashTable) attributes = secret_attributes_build(&kSchema, "slot", request->id, nullptr);
  if (request->operation == Request::kWrite) {
    reply(task, write_key(service, attributes, request->key, cancellable));
    return;
  }

  // Exact slot matches only. Search never requests unlock or secret values.
  GList* matches = secret_service_search_sync(
      service, &kSchema, attributes, SECRET_SEARCH_ALL, cancellable, &error);
  SecretValue* key = nullptr;
  const Result result = error != nullptr
      ? service_error(error)
      : (request->operation == Request::kRead
             ? read_key(matches, cancellable, &key)
             : remove_keys(matches, cancellable));
  g_list_free_full(matches, g_object_unref);
  reply(task, result, key);
}

void finish_request(GObject*, GAsyncResult* result, gpointer) {
  auto* task = G_TASK(result);
  auto* request = static_cast<Request*>(g_task_get_task_data(task));
  std::unique_ptr<Reply> response(
      static_cast<Reply*>(g_task_propagate_pointer(task, nullptr)));
  if (response->status == kOk) {
    g_autoptr(FlValue) value = nullptr;
    if (response->key != nullptr) {
      const gchar* key = secret_value_get_text(response->key);
      if (key == nullptr || !g_utf8_validate(key, -1, nullptr)) {
        fl_method_call_respond_error(request->call, "missing", nullptr, nullptr, nullptr);
        return;
      }
      value = fl_value_new_string(key);
    }
    fl_method_call_respond_success(request->call, value, nullptr);
  } else {
    const gchar* code = response->status == kLocked ? "locked" :
                        response->status == kMissing ? "missing" :
                        response->status == kWriteUnconfirmed ? "write_unconfirmed" : "unavailable";
    fl_method_call_respond_error(request->call, code, nullptr, nullptr, nullptr);
  }
}

void handle_method(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  Request::Operation operation;
  if (g_str_equal(method, "read")) {
    operation = Request::kRead;
  } else if (g_str_equal(method, "write")) {
    operation = Request::kWrite;
  } else if (g_str_equal(method, "remove")) {
    operation = Request::kRemove;
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }

  FlValue* args = fl_method_call_get_args(call);
  FlValue* id = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                    ? fl_value_lookup_string(args, "id")
                    : nullptr;
  const gchar* slot = id != nullptr && fl_value_get_type(id) == FL_VALUE_TYPE_STRING
                          ? fl_value_get_string(id)
                          : "";
  // Transcription profile slots are disjoint from existing chat slots.
  const gchar* hex = g_str_has_prefix(slot, "transcription-")
                         ? slot + std::strlen("transcription-")
                         : slot;
  if (std::strlen(hex) != 32 ||
      std::strspn(hex, "0123456789abcdef") != 32) {
    fl_method_call_respond_error(call, "unavailable", nullptr, nullptr, nullptr);
    return;
  }

  SecretValue* key = nullptr;
  if (operation == Request::kWrite) {
    FlValue* value = fl_value_lookup_string(args, "key");
    if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
      fl_method_call_respond_error(call, "unavailable", nullptr, nullptr, nullptr);
      return;
    }
    key = secret_value_new(fl_value_get_string(value), -1, "text/plain");
  }

  g_autoptr(GCancellable) cancellable = g_cancellable_new();
  const guint deadline = g_timeout_add_seconds(12, [](gpointer data) -> gboolean {
    g_cancellable_cancel(G_CANCELLABLE(data));
    return G_SOURCE_CONTINUE;
  }, cancellable);
  auto* request = new Request{operation, FL_METHOD_CALL(g_object_ref(call)),
                              g_strdup(slot), key, deadline};
  g_autoptr(GTask) task = g_task_new(nullptr, cancellable, finish_request, nullptr);
  g_task_set_task_data(task, request, [](gpointer data) {
    delete static_cast<Request*>(data);
  });
  g_task_set_check_cancellable(task, FALSE);
  g_task_run_in_thread(task, run_request);
}

}  // namespace

FlMethodChannel* register_provider_keyring(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel =
      fl_method_channel_new(messenger, kChannel, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle_method, nullptr, nullptr);
  return channel;
}
