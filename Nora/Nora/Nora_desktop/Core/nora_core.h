/* nora_core.h — общий C-интерфейс ядра Nora Desktop.
 *
 * Единая точка входа для Swift: собираются четыре слоя —
 *   sysmon.c        (C)       — снимок системы: память, CPU, диск, сеть, IP
 *   metrics.cpp     (C++)     — сглаживание скорости сети и история значений
 *   audio_bridge.m  (Obj-C)   — системная громкость и mute через CoreAudio
 * Файл компилируется и как C, и как C++ (extern "C" ниже).
 */
#ifndef NORA_CORE_H
#define NORA_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ─── sysmon.c ──────────────────────────────────────────────── */

typedef struct {
    double ram_total_gb;
    double ram_free_gb;
    double ram_used_gb;
    double ram_used_ratio;     /* 0..1 */
    double cpu_load;           /* 0..1, за интервал между вызовами */
    double disk_total_gb;
    double disk_free_gb;
    double disk_used_gb;
    double disk_used_ratio;    /* 0..1 */
    double uptime_seconds;
    uint64_t net_rx_bytes;     /* суммарно принято, байт */
    uint64_t net_tx_bytes;     /* суммарно отдано, байт */
} nora_snapshot;

/* Заполняет снимок. CPU считается как разница с предыдущим вызовом,
   поэтому первый вызов вернёт 0 — это нормально. */
void nora_sample(nora_snapshot *out);

void nora_machine_model(char *buf, int len);
void nora_os_version(char *buf, int len);
void nora_hostname(char *buf, int len);
void nora_local_ip(char *buf, int len);
void nora_uptime_text(char *buf, int len);

/* Размер каталога рекурсивно, в мегабайтах (-1 при ошибке). */
double nora_dir_size_mb(const char *path);

/* Удаляет СОДЕРЖИМОЕ каталога (сам каталог остаётся).
   Возвращает освобождённые байты, -1 если каталог недоступен. */
long long nora_clear_dir(const char *path);

/* ─── metrics.cpp ───────────────────────────────────────────── */

/* Скорость сети в МБ/с со сглаживанием. series: 0 — приём, 1 — отдача.
   Значение попадает в историю (для графика). */
double nora_net_rate(int series, uint64_t total_bytes);

int    nora_hist_count(int series);      /* сколько точек накоплено */
double nora_hist_at(int series, int i);  /* i: 0 — самая старая точка */
int    nora_hist_capacity(void);         /* максимум точек */
void   nora_hist_reset(int series);

/* ─── audio_bridge.m ────────────────────────────────────────── */

double nora_audio_volume(void);          /* 0..1, -1 при ошибке */
int    nora_audio_set_volume(double v);  /* 0 — успех */
int    nora_audio_muted(void);           /* 1 — звук выключен, -1 ошибка */
int    nora_audio_set_muted(int on);

/* Микрофоны: какое устройство входа выбрано системой и какое из них встроенное. */
unsigned int nora_audio_default_input(void);   /* 0 — нет устройства */
unsigned int nora_audio_builtin_input(void);   /* 0 — встроенного нет */
char        *nora_audio_device_name(unsigned int device); /* строку освобождать free() */

/* Микрофон: тишина на выбранном входе. Возвращают 0 при успехе, -1 при ошибке. */
int nora_mic_muted(void);            /* 1 — вход в тишине, 0 — звучит */
int nora_mic_set_muted(int on);      /* запоминает уровень и возвращает его обратно */


#ifdef __cplusplus
}
#endif
#endif /* NORA_CORE_H */
