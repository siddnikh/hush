// Stand-in for an ad-hoc signed browser that keeps its cookie key in the keychain.
// Usage: fakebrowser <keychain> <service> create|read|probe
//   create  store a fresh random secret (this binary becomes the item's owner)
//   read    read it, letting macOS show a prompt if it wants to
//   probe   read it with UI disabled; exit 3 when macOS would have prompted
#include <Security/Security.h>
#include <stdio.h>
#include <string.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static const char *ACCOUNT = "Sim";

int main(int argc, char **argv) {
    if (argc != 4) { fprintf(stderr, "usage: %s <keychain> <service> create|read|probe\n", argv[0]); return 2; }
    const char *path = argv[1], *service = argv[2], *mode = argv[3];

    SecKeychainRef kc = NULL;
    OSStatus st = SecKeychainOpen(path, &kc);
    if (st) { fprintf(stderr, "open: %d\n", (int)st); return 2; }

    if (strcmp(mode, "create") == 0) {
        char secret[33];
        uint8_t raw[16];
        if (SecRandomCopyBytes(kSecRandomDefault, sizeof raw, raw)) return 2;
        for (int i = 0; i < 16; i++) snprintf(secret + 2 * i, 3, "%02x", raw[i]);
        st = SecKeychainAddGenericPassword(kc, (UInt32)strlen(service), service, (UInt32)strlen(ACCOUNT), ACCOUNT,
                                           32, secret, NULL);
        if (st) { fprintf(stderr, "create: %d\n", (int)st); return 2; }
        printf("%s\n", secret);
        return 0;
    }

    if (strcmp(mode, "probe") == 0) SecKeychainSetUserInteractionAllowed(false);

    UInt32 len = 0;
    void *data = NULL;
    st = SecKeychainFindGenericPassword(kc, (UInt32)strlen(service), service, (UInt32)strlen(ACCOUNT), ACCOUNT,
                                        &len, &data, NULL);
    if (strcmp(mode, "probe") == 0) {
        SecKeychainSetUserInteractionAllowed(true);
        // With UI disabled, partition-list refusals surface as errSecAuthFailed, not errSecInteractionNotAllowed.
        if (st == errSecInteractionNotAllowed || st == errSecAuthFailed) { fprintf(stderr, "would prompt\n"); return 3; }
    }
    if (st == errSecAuthFailed || st == errSecUserCanceled) { fprintf(stderr, "denied: %d\n", (int)st); return 4; }
    if (st) { fprintf(stderr, "read: %d\n", (int)st); return 2; }
    printf("%.*s\n", (int)len, (const char *)data);
    SecKeychainItemFreeContent(NULL, data);
    return 0;
}
