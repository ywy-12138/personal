#import <Foundation/Foundation.h>
#include <mach-o/loader.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <stdlib.h>
#include <string.h>
#define PrivClass(name) ((Class)objc_lookUpClass(#name))
/// The Darwin notification an app in a multitasking window posts as a touch
/// begins on it, followed by the folder name of its container, so the window
/// it's in comes to the front. A touch on the app goes straight to it, past
/// Ncontainer.
#define LC_WINDOW_TOUCHED_NOTIFICATION_PREFIX "com.kdt.ncontainer.windowTouched."

/// The Darwin notification whose *state* (notify_set_state / notify_get_state,
/// so the host can read it synchronously inside a hit test) a LiveProcess guest
/// keeps up to date with whether its visible screen can go back, followed by the
/// folder name of its container. Only a confirmed can-go-back takes the
/// host's left-edge sensor away, leaving that edge to the guest's own pop;
/// root and unknown both go home (the right edge always does).
#define LC_GUEST_NAV_STATE_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestNavState."
#define LC_GUEST_NAV_STATE_UNKNOWN 0
#define LC_GUEST_NAV_STATE_ROOT 1
#define LC_GUEST_NAV_STATE_CAN_GO_BACK 2

/// The Darwin notification whose *state* a LiveProcess guest keeps up to
/// date with the interface orientation it actually wants (a video player
/// going landscape full screen, then back to portrait), followed by the
/// folder name of its container. The guest is the only process that can
/// see that ask: its hosted scene's settings diffs report the orientation
/// the host already gave it, so a landscape ask never reached the host
/// that way and the host never turned. State encoding: the desired
/// UIInterfaceOrientation in the low byte (0 = unknown / no ask standing),
/// the supported-orientation mask it was read from above it, for the log.
#define LC_GUEST_ORIENTATION_STATE_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestOrientationState."

/// The Darwin notification whose *state* the host keeps up to date with
/// where a maximized guest stands in its leaving, followed by the folder
/// name of its container, the guestNavState pattern in the other
/// direction. The low byte is the word; the sequence above it names
/// this saying of it, so the guest's acknowledgement (below) can be
/// told from an earlier word's. Minimizing is true background: the
/// window hides, its scene stays foreground, and the guest process
/// keeps running exactly as it stood -- nothing is suspended, frozen
/// or held, and the audio session is never touched.
///
/// State 2 is resign/inactive alone, said when a maximized window
/// starts leaving (an edge swipe's began, or a code close before
/// anything is captured or hidden): the guest hooks deliver the
/// public resign words (scene/app delegate and notifications, never
/// both delegates), so an app that covers itself on resigning -- a
/// privacy mask -- has its own cover standing before the host
/// captures the card still. Nothing else stops: video keeps playing
/// under the finger, audio untouched. A spring-back answers it with
/// state 0, the matching become-active, and nothing was paused by
/// the host to undo.
/// State 1 is minimized, at the commit that takes the window away:
/// the one thing that stops is video (a player standing in an
/// AVPlayerLayer; see the guest hooks), paused and remembered,
/// because a picture nobody can see should not keep decoding. Audio
/// -- an AVAudioPlayer, or an AVPlayer with no layer -- is never
/// touched: it keeps playing at the desktop, and a play asked for
/// while minimized is let through, which is the door a Control
/// Center restart comes in by.
/// State 0 is back on the glass (a reopen, a spring-back): the
/// become-active answering a standing resign is delivered first,
/// and only then does the video the minimize paused resume at its
/// rate. Only a maximized window ever posts 2 or 1; a small, split
/// or picture-in-picture window keeps playing wherever it goes and
/// no word is made for it. The state (not just the post) is what
/// lets a guest that missed the post -- relaunched minimized, or
/// starting a video only after the commit -- read the word standing
/// and obey it, and what it syncs from on becoming active so a
/// clear already posted is never answered with a re-pause.
#define LC_GUEST_MINIMIZED_STATE_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestMinimizedState."
#define LC_GUEST_MINIMIZED_STATE_FOREGROUND 0
#define LC_GUEST_MINIMIZED_STATE_MINIMIZED 1
#define LC_GUEST_MINIMIZED_STATE_RESIGNED 2

/// The guest's acknowledgement of the host word above, as the
/// *state* of a Darwin notification named for the container: the
/// sequence of the last word the guest hooks applied (resign
/// delivered, become-active delivered, minimize applied). A code
/// close waits for the resign's ack -- bounded, then proceeds --
/// before capturing or hiding, so the capture reads the guest's
/// own resigned interface (its privacy mask where it has one)
/// instead of racing it in the same breath.
#define LC_GUEST_LIFECYCLE_ACK_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestLifecycleAck."

/// The Darwin notification whose *state* a LiveProcess guest keeps up to
/// date with whether its audio is actually playing,
/// followed by the folder name of its container, the guestNavState
/// pattern. State 1 while audio is turning -- an AVAudioPlayer, or
/// an AVPlayer with no layer: sound actually being made, minimized
/// or not. State 2 while no audio turns but a video player stands
/// paused by a minimize with its resume owed -- the picture the
/// reopen (or a restart the app itself answers) brings back.
/// State 0 otherwise. The host reads the standing state when it
/// enforces its background cap: a guest making sound (1) is never
/// the one taken away, and a minimized-video one (2) is taken only
/// after every silent guest past the limit; the state is the whole
/// channel -- the guest sets it as playback starts and stops, and
/// no post is needed for a reader that only asks at enforcement
/// time. Nothing here freezes a minimized guest either way, so a
/// Control Center restart is answered by the live guest exactly as
/// the minimize promises.
#define LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestAudioPlaying."

/// The Darwin notification whose *state* a LiveProcess guest keeps up to
/// date with its own screen-awake ask, followed by the folder name of
/// its container, the guestAudioPlaying pattern. State 1 while the
/// guest app currently has UIApplication.idleTimerDisabled set -- the
/// ask a video player, navigation app or game makes so the screen
/// does not auto-lock under it -- and 0 while it does not. The guest
/// has to publish the ask because it cannot act on it itself: the
/// idle timer belongs to the host app that owns the screen, and the
/// guest runs as a hosted LiveProcess scene in its own process, so
/// setting idleTimerDisabled there never reaches the host and the
/// system auto-lock still fires mid-video. The host reads the
/// standing state and hears the post on change, and mirrors the ask
/// onto its own idle timer while that guest is the one on screen
/// (its per-app screen-awake setting can override either way); the
/// guest side only reports the ask, exactly as the app set it. The
/// guest resets the state to 0 as its hooks install, before any app
/// code runs, so a 1 a previous run of this container left standing
/// never keeps the screen awake for a run that has asked for
/// nothing.
#define LC_GUEST_KEEP_SCREEN_AWAKE_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestKeepScreenAwake."

const char **_CFGetProgname(void) __attribute__((weak_import));
const char **_CFGetProcessPath(void) __attribute__((weak_import));
int _NSGetExecutablePath(char* buf, uint32_t* bufsize);
int csops_audittoken(pid_t pid, unsigned int ops, void * useraddr, size_t usersize, audit_token_t * token);
#define CS_DEBUGGED 0x10000000
int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
void os_unfair_recursive_lock_lock_with_options(void* lock, uint32_t options);
void os_unfair_recursive_lock_unlock(void* lock);
bool os_unfair_recursive_lock_trylock(void* lock);
bool os_unfair_recursive_lock_tryunlock4objc(void* lock);

struct dyld_all_image_infos *_alt_dyld_get_all_image_infos(void);
void *getDyldBase(void);
void init_bypassDyldLibValidation(void);
kern_return_t builtin_vm_protect(mach_port_name_t task, mach_vm_address_t address, mach_vm_size_t size, boolean_t set_max, vm_prot_t new_prot);
void *jitless_hook_dlopen(const char *path, int mode);

uint64_t aarch64_get_tbnz_jump_address(uint32_t instruction, uint64_t pc);
uint64_t aarch64_emulate_adrp(uint32_t instruction, uint64_t pc);
bool aarch64_emulate_add_imm(uint32_t instruction, uint32_t *dst, uint32_t *src, uint32_t *imm);
uint64_t aarch64_emulate_adrp_add(uint32_t instruction, uint32_t addInstruction, uint64_t pc);
uint64_t aarch64_emulate_adrp_ldr(uint32_t instruction, uint32_t ldrInstruction, uint64_t pc);

// Signature compatibility for swizzling, by type encoding. Exact string
// equality is too strict for the hooks already in the tree (a hook written
// with NSUInteger/NSInteger/bool where the original uses an enum/BOOL, or
// id where it uses a named class, is the same calling convention), and
// exchanging truly different signatures is how a renamed or re-typed
// private method turns into a crash after an iOS update. So encodings are
// normalised to calling-convention categories before comparing: every
// integer/bool/char type is one category, every pointer-like type
// (object, class, selector, block, C pointer) is one, float and double
// stay distinct, and struct/union types keep their name and normalised
// fields so a changed layout does not pass. Offsets and qualifiers are
// dropped. Anything unparseable does not match, and the swizzle is skipped.
static inline const char *lc_swizzle_normalize_type(const char *p, char *out, char *outEnd) {
    while(*p == 'r' || *p == 'n' || *p == 'N' || *p == 'o' || *p == 'O' || *p == 'R' || *p == 'V') p++;
    if(!*p) return NULL;
    char category;
    switch(*p) {
        case 'c': case 'C': case 's': case 'S': case 'i': case 'I':
        case 'l': case 'L': case 'q': case 'Q': case 'B':
            category = 'i'; p++; break;
        case 'f': case 'd': case 'D': case 'v':
            category = *p; p++; break;
        case '@': case '#': case ':': case '*': case '?':
            category = 'p'; p++;
            if(category == 'p' && p[-1] == '@') {
                if(*p == '?') { // block, optionally with <signature>
                    p++;
                    if(*p == '<') {
                        int depth = 0;
                        do {
                            if(*p == '<') depth++;
                            else if(*p == '>') depth--;
                            p++;
                        } while(*p && depth > 0);
                        if(depth != 0) return NULL;
                    }
                }
                else if(*p == '"') { // @"ClassName" / @"<Protocol>"
                    p++;
                    while(*p && *p != '"') p++;
                    if(*p != '"') return NULL;
                    p++;
                }
            }
            break;
        case '^': {
            // Pointer: the pointee does not change the calling convention.
            category = 'p'; p++;
            // Sized for a struct pointee's whole normalised form: at
            // 64 bytes a pointer to a wide struct failed to normalise
            // and its swizzle was silently skipped.
            char scratch[512];
            const char *next = lc_swizzle_normalize_type(p, scratch, scratch + sizeof(scratch));
            if(!next) return NULL;
            p = next;
            break;
        }
        case '{': case '(': {
            char close = (*p == '{') ? '}' : ')';
            if(out + 2 >= outEnd) return NULL;
            *out++ = (*p == '{') ? 'S' : 'U';
            *out++ = '{';
            p++;
            // Struct/union name, up to '=' (fields follow) or the close.
            while(*p && *p != '=' && *p != close) {
                if(out + 1 >= outEnd) return NULL;
                *out++ = *p++;
            }
            if(*p == '=') {
                p++;
                while(*p && *p != close) {
                    // Field name in quotes, when present, is not layout.
                    if(*p == '"') {
                        p++;
                        while(*p && *p != '"') p++;
                        if(*p != '"') return NULL;
                        p++;
                        continue;
                    }
                    const char *next = lc_swizzle_normalize_type(p, out, outEnd - 1);
                    if(!next) return NULL;
                    p = next;
                    while(out < outEnd && *out) out++;
                }
            }
            if(*p != close) return NULL;
            p++;
            if(out + 1 >= outEnd) return NULL;
            *out++ = '}';
            *out = '\0';
            return p;
        }
        case '[': {
            category = 'a'; p++;
            while(*p >= '0' && *p <= '9') p++;
            char scratch[512];
            const char *next = lc_swizzle_normalize_type(p, scratch, scratch + sizeof(scratch));
            if(!next || *next != ']') return NULL;
            p = next + 1;
            break;
        }
        case 'b': // bitfield: width follows, still integer-category
            category = 'i'; p++;
            while(*p >= '0' && *p <= '9') p++;
            break;
        default:
            return NULL;
    }
    if(out + 1 >= outEnd) return NULL;
    *out++ = category;
    *out = '\0';
    return p;
}

static inline bool lc_swizzle_normalize_encoding(const char *encoding, char *out, size_t outSize) {
    if(!encoding || !*encoding || outSize < 2) return false;
    char *cursor = out;
    char *end = out + outSize;
    const char *p = encoding;
    while(*p) {
        const char *next = lc_swizzle_normalize_type(p, cursor, end);
        if(!next) return false;
        p = next;
        while(*p >= '0' && *p <= '9') p++; // argument offset
        while(cursor < end && *cursor) cursor++;
        if(cursor >= end - 1) return false;
    }
    return cursor > out;
}

static inline bool lc_method_signatures_compatible(Method a, Method b) {
    if(!a || !b) return false;
    if(method_getNumberOfArguments(a) != method_getNumberOfArguments(b)) return false;
    char normalizedA[512], normalizedB[512];
    if(!lc_swizzle_normalize_encoding(method_getTypeEncoding(a), normalizedA, sizeof(normalizedA))) return false;
    if(!lc_swizzle_normalize_encoding(method_getTypeEncoding(b), normalizedB, sizeof(normalizedB))) return false;
    return strcmp(normalizedA, normalizedB) == 0;
}

static inline bool lc_class_has_own_method(Class class, SEL action) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(class, &count);
    bool own = false;
    for(unsigned int i = 0; i < count; i++) {
        if(method_getName(methods[i]) == action) { own = true; break; }
    }
    free(methods);
    return own;
}

// Exchange only when the class and both methods exist and their signatures
// are compatible; otherwise leave the original implementation alone (the
// feature behind the hook degrades, nothing crashes). An inherited method
// is first copied onto the target class, so the exchange can never rewrite
// a superclass other classes share.
static inline void lc_swizzle(Class class, SEL originalAction, SEL swizzledAction, bool classMethod) {
    if(!class || !originalAction || !swizzledAction || originalAction == swizzledAction) return;
    Class target = classMethod ? object_getClass(class) : class;
    if(!target) return;
    Method original = class_getInstanceMethod(target, originalAction);
    Method swizzled = class_getInstanceMethod(target, swizzledAction);
    if(!original || !swizzled || original == swizzled) return;
    if(!lc_method_signatures_compatible(original, swizzled)) return;
    if(!lc_class_has_own_method(target, originalAction)) {
        if(!class_addMethod(target, originalAction, method_getImplementation(original), method_getTypeEncoding(original))) return;
        original = class_getInstanceMethod(target, originalAction);
    }
    if(!lc_class_has_own_method(target, swizzledAction)) {
        if(!class_addMethod(target, swizzledAction, method_getImplementation(swizzled), method_getTypeEncoding(swizzled))) return;
        swizzled = class_getInstanceMethod(target, swizzledAction);
    }
    if(!original || !swizzled || original == swizzled) return;
    method_exchangeImplementations(original, swizzled);
}

static inline void swizzle(Class class, SEL originalAction, SEL swizzledAction) {
    lc_swizzle(class, originalAction, swizzledAction, false);
}

static inline void swizzleClassMethod(Class class, SEL originalAction, SEL swizzledAction) {
    lc_swizzle(class, originalAction, swizzledAction, true);
}

@interface NSUserDefaults(LiveContainer)
+ (instancetype)lcUserDefaults;
+ (instancetype)lcSharedDefaults;
+ (NSString *)lcAppGroupPath;
+ (NSString *)lcAppUrlScheme;
+ (NSBundle *)lcMainBundle;
+ (NSDictionary *)guestAppInfo;
+ (NSDictionary *)guestContainerInfo;
+ (bool)isLiveProcess;
+ (bool)isSharedApp;
+ (NSString*)lcGuestAppId;
+ (NSString*)lcLaunchURL;
@end

@interface NSDictionary(lc)
- (BOOL)writeBinToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile;
@end
