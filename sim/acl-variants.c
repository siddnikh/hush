// Isolates which part of a password-authorised access edit a macOS version refuses.
// Usage: acl-variants <keychain> <password> <service> <mode> [app]
//   noop        save the item's access unchanged
//   noop-unlock unlock first, then save unchanged
//   acl <app>   add <app> to the decrypt ACL's trusted applications, then save
#include <Security/Security.h>
#include <stdio.h>
#include <string.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

extern OSStatus SecKeychainItemSetAccessWithPassword(SecKeychainItemRef, SecAccessRef, UInt32, const void *);

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s <keychain> <password> <service> noop|noop-unlock|acl [app]\n", argv[0]); return 2; }
    const char *path = argv[1], *pw = argv[2], *service = argv[3], *mode = argv[4];
    SecKeychainRef kc = NULL;
    SecKeychainItemRef item = NULL;
    SecAccessRef access = NULL;
    OSStatus st;

    if ((st = SecKeychainOpen(path, &kc))) { printf("open %d\n", (int)st); return 2; }
    if (strcmp(mode, "noop-unlock") == 0 && (st = SecKeychainUnlock(kc, (UInt32)strlen(pw), pw, true))) {
        printf("unlock %d\n", (int)st); return 2;
    }
    SecKeychainSetUserInteractionAllowed(false);
    if ((st = SecKeychainFindGenericPassword(kc, (UInt32)strlen(service), service, 3, "Sim", NULL, NULL, &item))) {
        printf("find %d\n", (int)st); return 2;
    }
    if ((st = SecKeychainItemCopyAccess(item, &access))) { printf("copy-access %d\n", (int)st); return 2; }

    if (strcmp(mode, "acl") == 0) {
        if (argc < 6) { printf("acl needs an app path\n"); return 2; }
        SecTrustedApplicationRef app = NULL;
        if ((st = SecTrustedApplicationCreateFromPath(argv[5], &app))) { printf("trusted-app %d\n", (int)st); return 2; }
        CFArrayRef acls = NULL;
        SecAccessCopyACLList(access, &acls);
        int edited = 0;
        for (CFIndex i = 0; acls && i < CFArrayGetCount(acls); i++) {
            SecACLRef acl = (SecACLRef)CFArrayGetValueAtIndex(acls, i);
            CFArrayRef auths = SecACLCopyAuthorizations(acl);
            int decrypt = auths && CFArrayContainsValue(auths, CFRangeMake(0, CFArrayGetCount(auths)), kSecACLAuthorizationDecrypt);
            if (auths) CFRelease(auths);
            if (!decrypt) continue;
            CFArrayRef apps = NULL;
            CFStringRef desc = NULL;
            SecKeychainPromptSelector sel = 0;
            SecACLCopyContents(acl, &apps, &desc, &sel);
            if (!apps) continue;
            CFMutableArrayRef list = CFArrayCreateMutableCopy(NULL, 0, apps);
            CFArrayAppendValue(list, app);
            if ((st = SecACLSetContents(acl, list, desc ? desc : CFSTR("x"), sel))) { printf("acl-set %d\n", (int)st); return 2; }
            edited++;
        }
        if (!edited) { printf("no decrypt ACL with an app list\n"); return 2; }
    }

    st = SecKeychainItemSetAccessWithPassword(item, access, (UInt32)strlen(pw), pw);
    printf("save %d\n", (int)st);
    return st ? 1 : 0;
}
