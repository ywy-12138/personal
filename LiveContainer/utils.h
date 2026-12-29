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
/// whether a maximized guest is being taken away -- an edge gesture
/// has the finger, then the app switcher or the desktop if it
/// commits -- followed by the folder name of its container, the
/// guestNavState pattern in the other direction. State 1 is held:
/// the guest truly pauses (its players, its audio session), because
/// the scene settings alone never reach a player that keeps its own
/// time, and the deactivated half of them cannot be written at all
/// until real deactivation reasons have been observed on that
/// scene -- video and sound played on under the first edge finger,
/// under the cards and at the desktop. State 2 is held inactive,
/// the edge gesture alone before any real deactivation reasons
/// have been observed on that scene: the scene settings stay
/// foreground (a background hold under the finger froze the last
/// playing frame with no paused UI drawn over it, and the
/// background/foreground cycle flashed on the spring-back), so
/// the guest pauses as in state 1 and is also told it resigns
/// active, in the public lifecycle words, so its own UI pauses
/// with it; clearing to 0 tells it it becomes active again, and
/// committing to 1 retires that resign with no become-active in
/// between, the real background transition following it. State 0
/// is coming back (a spring-back, a reopen): whatever the hold
/// paused resumes, on becoming active. Only a maximized window
/// ever posts 1 or 2; a small or split window keeps playing
/// wherever it goes, and no post is made for it. The state (not
/// just the post) is what lets a guest that missed the post --
/// relaunched, or playing only after the commit -- read the hold
/// standing and obey it, and what it syncs from on becoming
/// active so a clear already posted is never answered with a
/// re-pause on the landing. The audio-allowed bit below narrows
/// what a hold may stop for a guest whose own bundle declares
/// the audio background mode: the hold is then lifecycle only --
/// the guest resigns / backgrounds as above, but must not stop
/// its sound, its players or its audio session. Without the bit
/// the hold is forced exactly as it always was: players paused,
/// session deactivated, nothing playing on at the desktop.
#define LC_GUEST_BACKGROUND_STATE_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestBackgroundState."
#define LC_GUEST_BACKGROUND_STATE_FOREGROUND 0
#define LC_GUEST_BACKGROUND_STATE_HELD 1
#define LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE 2
/// Bit above the base state: the guest's own Info.plist declares
/// the audio background mode, so a hold pauses its picture and
/// resigns it as before but must not stop its sound (see the
/// guest hooks). Set by the host on every post, foreground
/// included, so the standing state always carries the tier; a
/// standing state without it (posted before this bit existed)
/// reads as not allowed. The host's and LiveProcess's own audio
/// declarations never set it -- only the guest bundle's does.
#define LC_GUEST_BACKGROUND_STATE_AUDIO_ALLOWED (1ULL << 2)
/// Bit above the audio bit: the grace period after a maximized
/// commit home has run out with the guest still hidden and not
/// playing audio, so the guest should stand down further --
/// lower its own process priority and take a synthetic memory
/// warning, the closest this container gets to iOS leaving a
/// background app alone until it is wanted again. Only ever set
/// beside the plain held base state (never held-inactive, where
/// the finger may still spring back, and never foreground: the
/// clear that brings the guest back is also the word that
/// restores its priority). It narrows nothing about the audio
/// tier: a guest publishing that its audio is playing is never
/// sent it, and the forced/audio split above decodes exactly as
/// before, this bit masked out of both reads.
#define LC_GUEST_BACKGROUND_STATE_DOWNGRADED (1ULL << 3)
/// Bit above the downgrade bit: the guest has stood hidden and
/// background-held past the longer grace (about seventy seconds
/// in total) and should suspend its own threads, watcher aside,
/// until the clear -- the container's closest approach to iOS
/// freezing a background process, done from inside because no
/// one here holds RunningBoard's privilege to freeze another
/// process. Only ever set beside plain held and the downgrade
/// bit, never for a guest publishing playing or
/// remote-resumable audio (a frozen guest cannot answer the
/// Control Center), and never where the user's
/// LCBackgroundSuspendEnabled switch is off. The clear is the
/// only word that resumes it, so the host sends it from one
/// reopen funnel every door passes
/// (lc_clearSceneHoldForReopen), never per door.
#define LC_GUEST_BACKGROUND_STATE_SUSPENDED (1ULL << 4)
#define LC_GUEST_BACKGROUND_STATE_BASE_MASK 0x3ULL

static inline uint64_t lc_guest_background_base_state(uint64_t state) {
    return state & LC_GUEST_BACKGROUND_STATE_BASE_MASK;
}
static inline bool lc_guest_background_audio_allowed(uint64_t state) {
    return (state & LC_GUEST_BACKGROUND_STATE_AUDIO_ALLOWED) != 0;
}
static inline bool lc_guest_background_downgraded(uint64_t state) {
    return (state & LC_GUEST_BACKGROUND_STATE_DOWNGRADED) != 0;
}
static inline bool lc_guest_background_suspended(uint64_t state) {
    return (state & LC_GUEST_BACKGROUND_STATE_SUSPENDED) != 0;
}

/// The Darwin notification whose *state* a LiveProcess guest keeps
/// up to date with whether its audio is actually playing,
/// followed by the folder name of its container, the guestNavState
/// pattern. State 1 while a player is turning. State 2 while
/// nothing turns but an audio-allowed guest stands held with a
/// wanted or hold-paused player -- the paused video the user
/// may restart from the Control Center, which only a live
/// guest can answer, so the suspend grace reads 2 as an
/// exemption where the cap, which cares about sound actually
/// made, does not. State 0 otherwise. The
/// host reads the standing state when it enforces its background
/// cap, so a guest making sound is not the one taken away; the
/// state is the whole channel -- the guest sets it as playback
/// starts and stops, and no post is needed for a reader that only
/// asks at enforcement time.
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

/// The Darwin notification a LiveProcess guest posts after it has
/// written its own switcher still (`LCSwitcherStill.jpg` in its
/// container folder, the file the host's still store also keeps),
/// followed by the folder name of its container, the pattern
/// above. The guest pictures itself before it resigns, so its
/// still can be fresher than anything the host captures after
/// the background hold; the post is only the word that a newer
/// file stands -- the file's modification time is what the host
/// arbitrates by, so a missed post costs freshness, never
/// correctness.
#define LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX "com.kdt.ncontainer.guestStillWritten."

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
