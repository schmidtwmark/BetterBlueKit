#ifndef BETTERBLUEKIT_C_H
#define BETTERBLUEKIT_C_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Callback invoked asynchronously when an operation finishes.
 *
 * `json_payload` is a valid UTF-8 JSON string for the duration of the callback.
 * Copy it before returning if you need to retain it.
 * When `ok` is true, `json_payload` holds the typed success result.
 * When `ok` is false, `json_payload` holds a structured APIError JSON object.
 */
typedef void (*bbk_completion_callback)(
    void *ctx,
    bool ok,
    const char *json_payload
);

/**
 * Callback invoked whenever BetterBlueKit emits an asynchronous event
 * (e.g., "httpLog", "bbLog", "rememberMeTokenRotated", "refreshTokenRotated").
 *
 * `event_type` and `json_payload` are valid UTF-8 strings for the duration of
 * the callback. Copy them before returning if you need to retain them.
 */
typedef void (*bbk_event_callback)(
    void *ctx,
    const char *event_type,
    const char *json_payload
);

/**
 * Initializes the BetterBlueKit runtime.
 *
 * `ca_bundle_path` may be NULL or empty on platforms with native system trust
 * stores (Apple OSes, standard Linux). On Android or embedded environments
 * where libcurl cannot auto-discover OS roots, pass the path to a PEM CA
 * bundle file before creating clients or issuing requests.
 *
 * Returns true if initialization succeeded (or if no CA path was needed).
 */
bool bbk_init(const char *ca_bundle_path);

/**
 * Registers a process-wide log callback for BBLogger diagnostic messages.
 * Pass NULL for `cb` to restore default console logging.
 */
void bbk_set_log_callback(bbk_event_callback cb, void *ctx);

/**
 * Returns a newly allocated JSON string describing the compiled BetterBlueKit
 * runtime (library, operatingSystem, architecture, caBundlePath).
 * Caller must free the returned string with `bbk_string_free`.
 */
char *bbk_version(void);

/**
 * Returns a newly allocated JSON array of supported region raw values
 * (e.g., ["US","CA","EU",...]) for `brand` ("hyundai", "kia", "genesis").
 * Caller must free with `bbk_string_free`.
 */
char *bbk_supported_regions(const char *brand);

/**
 * Returns a newly allocated JSON array of beta region raw values for `brand`.
 * Caller must free with `bbk_string_free`.
 */
char *bbk_beta_regions(const char *brand);

/**
 * Returns true if the given `brand` and `region` require a service PIN.
 */
bool bbk_requires_pin(const char *brand, const char *region);

/**
 * Creates a BetterBlueKit API client from a JSON configuration object:
 * {
 *   "brand": "hyundai" | "kia" | "genesis",
 *   "region": "US" | "CA" | "EU" | "AU" | "CN" | "IN" | "NZ" | "JP" | "BR",
 *   "username": "...",
 *   "password": "...",
 *   "pin": "...",
 *   "accountId": "<UUID>",
 *   "refreshToken": "..." (optional),
 *   "rememberMeToken": "..." (optional),
 *   "deviceId": "..." (optional),
 *   "redactPII": true (optional, default true)
 * }
 *
 * On success returns a non-zero opaque handle and sets `*error_out` to NULL.
 * On failure returns 0 and writes a newly allocated JSON error string into
 * `*error_out` (if non-NULL), which the caller must free with `bbk_string_free`.
 */
uint64_t bbk_client_create(
    const char *config_json,
    bbk_event_callback event_cb,
    void *event_ctx,
    char **error_out
);

/**
 * Destroys a client handle previously returned by `bbk_client_create`.
 */
void bbk_client_destroy(uint64_t handle);

/**
 * Returns a newly allocated JSON array of optional feature names supported by
 * the client (e.g., ["mfa","evTripSummary","surroundView"]).
 * Caller must free with `bbk_string_free`.
 */
char *bbk_client_optional_features(uint64_t handle);

/**
 * Registers a device with the OEM backend (or generates a stable device ID).
 * Result JSON: { "deviceId": "..." }
 */
void bbk_client_register_device(
    uint64_t handle,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Authenticates the configured account.
 * Result JSON: AuthToken object, or error JSON (check errorType == "requiresMFA").
 */
void bbk_client_login(
    uint64_t handle,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Sends an MFA verification code.
 * Request JSON: { "xid": "...", "otpKey": "...", "method": "email" | "sms" }
 * Result JSON: { "sent": true }
 */
void bbk_client_send_mfa_code(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Verifies an MFA code.
 * Request JSON: { "xid": "...", "otpKey": "...", "code": "123456" }
 * Result JSON: { "rememberMeToken": "...", "sid": "..." }
 */
void bbk_client_verify_mfa_code(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Completes MFA login and returns an AuthToken.
 * Request JSON: { "sid": "...", "rmToken": "..." }
 * Result JSON: AuthToken object.
 */
void bbk_client_complete_mfa_login(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Fetches vehicles for the authenticated account.
 * Request JSON: { "authToken": { ... } }
 * Result JSON: JSON array of Vehicle objects.
 */
void bbk_client_fetch_vehicles(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Fetches vehicle status.
 * Request JSON: { "vehicle": { ... }, "authToken": { ... }, "cached": true }
 * Result JSON: VehicleStatus snapshot object.
 */
void bbk_client_fetch_vehicle_status(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Sends a remote command to a vehicle.
 * Request JSON: { "vehicle": { ... }, "authToken": { ... }, "command": { "type": "...", ... } }
 * Result JSON: { "sent": true }
 */
void bbk_client_send_command(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Fetches EV trip summaries (when supported by the client).
 * Request JSON: { "vehicle": { ... }, "authToken": { ... } }
 * Result JSON: JSON array of EVTripSummary objects.
 */
void bbk_client_fetch_ev_trip_summary(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Requests a new 360-degree surround-view capture from the vehicle.
 * Request JSON: { "vehicle": { ... }, "authToken": { ... } }
 * Result JSON: { "sent": true }
 */
void bbk_client_request_surround_view_capture(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Fetches surround-view captures currently stored on the server.
 * Request JSON: { "vehicle": { ... }, "authToken": { ... } }
 * Result JSON: JSON array of SurroundViewCapture snapshot objects.
 */
void bbk_client_fetch_surround_view_captures(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Fetches full JPEG imagery for a metadata-only surround-view capture.
 * Request JSON: { "capture": { ... }, "vehicle": { ... }, "authToken": { ... } }
 * Result JSON: SurroundViewCapture snapshot object with populated framesBase64.
 */
void bbk_client_fetch_surround_view_imagery(
    uint64_t handle,
    const char *request_json,
    void *ctx,
    bbk_completion_callback cb
);

/**
 * Returns the bundled BetterBlueKit troubleshooting markdown document.
 * Caller must free the returned string with `bbk_string_free`.
 */
char *bbk_troubleshooting_markdown(void);

/**
 * Frees a string previously returned by a BetterBlueKitC function.
 */
void bbk_string_free(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* BETTERBLUEKIT_C_H */
