#ifndef MK_HAAS_INPUT_H
#define MK_HAAS_INPUT_H

#import <Cocoa/Cocoa.h>
#import <CoreAudio/CoreAudio.h>

// Haasが音声入力デバイスを使用しているか。メインスレッドから1秒おきに呼ぶ。
// 1=使用中 2=未使用 3=Haas未起動 0=不明 (複数起動、CoreAudio未登録、取得失敗)
// 使用状態のフラグだけを読む。音声データやHaasの設定には触れない。macOS 14.4以降。
static inline int MKHaasInput(void) {
    NSArray<NSRunningApplication *> *apps =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@"dev.foxn2000.haas-dictation"];
    if (apps.count == 0) return 3;
    if (apps.count != 1) return 0;
    pid_t pid = apps.firstObject.processIdentifier;
    if (pid <= 0) return 0;

    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslatePIDToProcessObject,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectID process = kAudioObjectUnknown;
    UInt32 size = sizeof(process);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(pid), &pid, &size, &process) != noErr
        || size != sizeof(process) || process == kAudioObjectUnknown) return 0;

    UInt32 running = 0;
    size = sizeof(running);
    address.mSelector = kAudioProcessPropertyIsRunningInput;
    if (AudioObjectGetPropertyData(process, &address, 0, NULL, &size, &running) != noErr
        || size != sizeof(running)) return 0;
    return running ? 1 : 2;
}

#endif
