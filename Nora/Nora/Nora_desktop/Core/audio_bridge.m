/* audio_bridge.m — Objective-C мост к CoreAudio.
 *
 * Устройства вывода по-разному отдают громкость: у одних она есть на
 * «главном» элементе (0), у других — только на каналах (1, 2, ...).
 * Проверка на этом Mac показала, что элемент 0 не отвечает, а каналы 1 и 2
 * отдают значение. Поэтому сначала пробуем каналы, затем главный элемент.
 *
 * Mute: если устройство не поддерживает свойство Mute, глушим через
 * обнуление громкости и запоминаем прежний уровень, чтобы вернуть его.
 */
#include "nora_core.h"

#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioServices.h>
#import <Foundation/Foundation.h>

#include <math.h>
#include <stdlib.h>

#define NORA_MAX_CHANNELS 32

/* ─── устройство и каналы ───────────────────────────────────── */

static AudioDeviceID nora_default_output(void) {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 size = sizeof(dev);
    OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr,
                                             0, NULL, &size, &dev);
    if (st != noErr) return kAudioObjectUnknown;
    return dev;
}

static int nora_channels(AudioDeviceID dev,
                         AudioObjectPropertyElement *out, int max_channels) {
    if (dev == kAudioObjectUnknown || !out || max_channels <= 0) return 0;

    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(dev, &addr, 0, NULL, &size) != noErr ||
        size == 0) {
        return 0;
    }

    AudioBufferList *list = (AudioBufferList *)malloc(size);
    if (!list) return 0;

    int found = 0;
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, list) == noErr) {
        for (UInt32 i = 0; i < list->mNumberBuffers && found < max_channels; i++) {
            for (UInt32 c = 0; c < list->mBuffers[i].mNumberChannels &&
                               found < max_channels; c++) {
                out[found++] = (AudioObjectPropertyElement)(c + 1);
            }
        }
    }
    free(list);
    return found;
}

/* Заполняет список элементов для чтения/записи: каналы, а если их нет —
   главный элемент. Возвращает количество. */
static int nora_elements(AudioDeviceID dev, AudioObjectPropertyElement *out,
                         int max_channels) {
    int n = nora_channels(dev, out, max_channels);
    if (n == 0) {
        out[0] = kAudioObjectPropertyElementMain;
        n = 1;
    }
    return n;
}

/* ─── громкость ─────────────────────────────────────────────── */

/* Общая громкость устройства — та же, что у ползунка в строке меню.
   Её знают и Bluetooth-наушники, у которых громкости по каналам нет:
   раньше на них Нора читала ошибку, и ползунок стоял в нуле и не двигал звук. */
static AudioObjectPropertyAddress nora_virtual_volume_address(void) {
    AudioObjectPropertyAddress addr = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    return addr;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int nora_virtual_volume(AudioDeviceID dev, Float32 *out) {
    AudioObjectPropertyAddress addr = nora_virtual_volume_address();
    if (!AudioHardwareServiceHasProperty(dev, &addr)) return 0;
    UInt32 size = sizeof(*out);
    return AudioHardwareServiceGetPropertyData(dev, &addr, 0, NULL, &size, out) == noErr;
}

static int nora_set_virtual_volume(AudioDeviceID dev, Float32 value) {
    AudioObjectPropertyAddress addr = nora_virtual_volume_address();
    if (!AudioHardwareServiceHasProperty(dev, &addr)) return 0;
    Boolean settable = false;
    if (AudioHardwareServiceIsPropertySettable(dev, &addr, &settable) != noErr || !settable) return 0;
    return AudioHardwareServiceSetPropertyData(dev, &addr, 0, NULL, sizeof(value), &value) == noErr;
}
#pragma clang diagnostic pop

static double nora_volume_impl(AudioDeviceID dev) {
    Float32 level = 0.0f;
    if (nora_virtual_volume(dev, &level)) return level;

    AudioObjectPropertyElement els[NORA_MAX_CHANNELS];
    int n = nora_elements(dev, els, NORA_MAX_CHANNELS);
    if (n == 0) return -1.0;

    double sum = 0.0;
    int ok = 0;
    for (int i = 0; i < n; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioDevicePropertyScopeOutput,
            els[i]
        };
        Float32 value = 0.0f;
        UInt32 size = sizeof(value);
        if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &value) == noErr) {
            sum += value;
            ok++;
        }
    }
    return ok > 0 ? sum / ok : -1.0;
}

double nora_audio_volume(void) {
    AudioDeviceID dev = nora_default_output();
    if (dev == kAudioObjectUnknown) return -1.0;
    return nora_volume_impl(dev);
}

int nora_audio_set_volume(double v) {
    AudioDeviceID dev = nora_default_output();
    if (dev == kAudioObjectUnknown) return -1;

    if (v < 0.0) v = 0.0;
    if (v > 1.0) v = 1.0;

    if (nora_set_virtual_volume(dev, (Float32)v)) return 0;

    AudioObjectPropertyElement els[NORA_MAX_CHANNELS];
    int n = nora_elements(dev, els, NORA_MAX_CHANNELS);
    if (n == 0) return -1;

    int ok = 0;
    for (int i = 0; i < n; i++) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyVolumeScalar,
            kAudioDevicePropertyScopeOutput,
            els[i]
        };
        Float32 value = (Float32)v;
        Boolean settable = false;
        if (AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr && settable &&
            AudioObjectSetPropertyData(dev, &addr, 0, NULL,
                                       sizeof(value), &value) == noErr) {
            ok++;
        }
    }
    return ok > 0 ? 0 : -1;
}

/* ─── mute ──────────────────────────────────────────────────── */

/* Устройство может не уметь Mute — тогда глушим громкостью. */
static int    g_emulated_mute = 0;
static double g_saved_volume = 0.5;

static int nora_mute_supported(AudioDeviceID dev) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    Boolean settable = false;
    if (AudioObjectIsPropertySettable(dev, &addr, &settable) != noErr) return 0;
    if (settable) return 1;

    AudioObjectPropertyElement els[NORA_MAX_CHANNELS];
    int n = nora_channels(dev, els, NORA_MAX_CHANNELS);
    for (int i = 0; i < n; i++) {
        addr.mElement = els[i];
        settable = false;
        if (AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr && settable) {
            return 1;
        }
    }
    return 0;
}

static int nora_set_mute_property(AudioDeviceID dev, int on) {
    UInt32 value = on ? 1 : 0;
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectSetPropertyData(dev, &addr, 0, NULL, sizeof(value), &value) == noErr) {
        return 0;
    }

    AudioObjectPropertyElement els[NORA_MAX_CHANNELS];
    int n = nora_channels(dev, els, NORA_MAX_CHANNELS);
    int ok = 0;
    for (int i = 0; i < n; i++) {
        addr.mElement = els[i];
        if (AudioObjectSetPropertyData(dev, &addr, 0, NULL,
                                       sizeof(value), &value) == noErr) {
            ok++;
        }
    }
    return ok > 0 ? 0 : -1;
}

int nora_audio_muted(void) {
    if (g_emulated_mute) return 1;

    AudioDeviceID dev = nora_default_output();
    if (dev == kAudioObjectUnknown) return -1;

    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    UInt32 value = 0;
    UInt32 size = sizeof(value);
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &value) == noErr) {
        return value ? 1 : 0;
    }

    AudioObjectPropertyElement els[NORA_MAX_CHANNELS];
    int n = nora_channels(dev, els, NORA_MAX_CHANNELS);
    for (int i = 0; i < n; i++) {
        addr.mElement = els[i];
        value = 0;
        size = sizeof(value);
        if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &value) == noErr) {
            return value ? 1 : 0;
        }
    }
    return 0;   /* свойства нет — считаем, что звук включён */
}

int nora_audio_set_muted(int on) {
    AudioDeviceID dev = nora_default_output();
    if (dev == kAudioObjectUnknown) return -1;

    if (nora_mute_supported(dev)) {
        g_emulated_mute = 0;
        return nora_set_mute_property(dev, on ? 1 : 0);
    }

    /* Запасной путь: обнуляем громкость, прежнюю запоминаем. */
    if (on) {
        double cur = nora_volume_impl(dev);
        if (cur > 0.0) g_saved_volume = cur;
        int r = nora_audio_set_volume(0.0);
        if (r == 0) g_emulated_mute = 1;
        return r;
    }

    int r = nora_audio_set_volume(g_saved_volume > 0.0 ? g_saved_volume : 0.5);
    if (r == 0) g_emulated_mute = 0;
    return r;
}

/* ─── микрофоны на вход ─────────────────────────────────────── */

static AudioDeviceID nora_default_input(void) {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 size = sizeof(dev);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &dev) != noErr)
        return kAudioObjectUnknown;
    return dev;
}

static int nora_has_input(AudioDeviceID dev) {
    if (dev == kAudioObjectUnknown) return 0;
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(dev, &addr, 0, NULL, &size) != noErr || size == 0)
        return 0;
    AudioBufferList *list = (AudioBufferList *)malloc(size);
    if (!list) return 0;
    int found = 0;
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, list) == noErr) {
        for (UInt32 i = 0; i < list->mNumberBuffers; i++) {
            if (list->mBuffers[i].mNumberChannels > 0) { found = 1; break; }
        }
    }
    free(list);
    return found;
}

unsigned int nora_audio_default_input(void) {
    return (unsigned int)nora_default_input();
}

/* Встроенный микрофон ищем по типу подключения: именно он ловит речь,
   когда системный вход переключён на виртуальное устройство без сигнала. */
unsigned int nora_audio_builtin_input(void) {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, NULL, &size) != noErr)
        return 0;
    UInt32 count = size / sizeof(AudioDeviceID);
    AudioDeviceID *ids = (AudioDeviceID *)malloc(size);
    if (!ids) return 0;

    unsigned int found = 0;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, ids) == noErr) {
        for (UInt32 i = 0; i < count; i++) {
            AudioDeviceID dev = ids[i];
            if (!nora_has_input(dev)) continue;
            UInt32 transport = 0;
            UInt32 tsize = sizeof(transport);
            AudioObjectPropertyAddress taddr = {
                kAudioDevicePropertyTransportType,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            if (AudioObjectGetPropertyData(dev, &taddr, 0, NULL, &tsize, &transport) != noErr)
                continue;
            if (transport == kAudioDeviceTransportTypeBuiltIn) { found = (unsigned int)dev; break; }
        }
    }
    free(ids);
    return found;
}

char *nora_audio_device_name(unsigned int device) {
    AudioDeviceID dev = (AudioDeviceID)device;
    if (dev == kAudioObjectUnknown) return NULL;
    CFStringRef name = NULL;
    UInt32 size = sizeof(name);
    AudioObjectPropertyAddress addr = {
        kAudioObjectPropertyName,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(dev, &addr, 0, NULL, &size, &name) != noErr || !name)
        return NULL;
    const char *utf8 = CFStringGetCStringPtr(name, kCFStringEncodingUTF8);
    char *copy = NULL;
    if (utf8) {
        copy = strdup(utf8);
    } else {
        CFIndex maxLen = CFStringGetMaximumSizeForEncoding(CFStringGetLength(name),
                                                          kCFStringEncodingUTF8) + 1;
        copy = (char *)malloc((size_t)maxLen);
        if (copy) {
            if (!CFStringGetCString(name, copy, maxLen, kCFStringEncodingUTF8)) {
                free(copy);
                copy = NULL;
            }
        }
    }
    CFRelease(name);
    return copy;
}

/* ─── Микрофон: тишина без смены устройства ─────────────────── */

static AudioObjectPropertyAddress nora_input_volume_address(void) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyVolumeScalar,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    return addr;
}

static AudioObjectPropertyAddress nora_input_mute_address(void) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    return addr;
}

/* Уровень входа до того, как его выключили: -1 — нечего возвращать. */
static Float32 nora_saved_input_volume = -1;

int nora_mic_muted(void) {
    AudioDeviceID dev = nora_default_input();
    if (dev == kAudioObjectUnknown) return -1;
    AudioObjectPropertyAddress vol = nora_input_volume_address();
    if (AudioObjectHasProperty(dev, &vol)) {
        Float32 value = 1;
        UInt32 size = sizeof(value);
        if (AudioObjectGetPropertyData(dev, &vol, 0, NULL, &size, &value) == noErr)
            return value <= 0.001f ? 1 : 0;
    }
    AudioObjectPropertyAddress mute = nora_input_mute_address();
    if (AudioObjectHasProperty(dev, &mute)) {
        UInt32 on = 0;
        UInt32 size = sizeof(on);
        if (AudioObjectGetPropertyData(dev, &mute, 0, NULL, &size, &on) == noErr)
            return on ? 1 : 0;
    }
    return -1;
}

int nora_mic_set_muted(int on) {
    AudioDeviceID dev = nora_default_input();
    if (dev == kAudioObjectUnknown) return -1;
    AudioObjectPropertyAddress vol = nora_input_volume_address();
    AudioObjectPropertyAddress mute = nora_input_mute_address();
    int volume_ok = AudioObjectHasProperty(dev, &vol);
    int mute_ok = AudioObjectHasProperty(dev, &mute);
    if (!volume_ok && !mute_ok) return -1;

    if (on) {
        if (volume_ok) {
            Float32 value = 1;
            UInt32 size = sizeof(value);
            if (AudioObjectGetPropertyData(dev, &vol, 0, NULL, &size, &value) == noErr
                && value > 0.001f) {
                nora_saved_input_volume = value;
            }
            Float32 zero = 0;
            AudioObjectSetPropertyData(dev, &vol, 0, NULL, sizeof(zero), &zero);
        }
        if (mute_ok) {
            UInt32 one = 1;
            AudioObjectSetPropertyData(dev, &mute, 0, NULL, sizeof(one), &one);
        }
        return 0;
    }

    if (mute_ok) {
        UInt32 zero = 0;
        AudioObjectSetPropertyData(dev, &mute, 0, NULL, sizeof(zero), &zero);
    }
    if (volume_ok) {
        Float32 back = nora_saved_input_volume > 0.001f ? nora_saved_input_volume : 0.8f;
        AudioObjectSetPropertyData(dev, &vol, 0, NULL, sizeof(back), &back);
    }
    nora_saved_input_volume = -1;
    return 0;
}
