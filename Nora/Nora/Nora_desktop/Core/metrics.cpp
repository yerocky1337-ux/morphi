/* metrics.cpp — C++ слой: скорость сети со сглаживанием и история значений.
 *
 * Счётчики интерфейсов в macOS монотонные, поэтому скорость — это дельта
 * байт, делённая на реальный интервал между вызовами. Сглаживание
 * асимметричное: вверх реагируем быстрее, вниз — плавнее, иначе цифра
 * «дёргается» на каждом пакете.
 */
#include "nora_core.h"

#include <cstring>
#include <sys/time.h>

namespace {

constexpr int kSeries = 2;   /* 0 — приём, 1 — отдача */
constexpr int kCapacity = 90; /* ~90 секунд истории при опросе раз в секунду */

struct Series {
    uint64_t last_bytes = 0;
    double   last_time = 0.0;
    double   smooth = 0.0;      /* МБ/с */
    bool     primed = false;
    double   history[kCapacity];
    int      count = 0;
    int      head = 0;
};

Series g_series[kSeries];

double now_seconds() {
    struct timeval tv;
    gettimeofday(&tv, nullptr);
    return static_cast<double>(tv.tv_sec) +
           static_cast<double>(tv.tv_usec) / 1000000.0;
}

}  // namespace

double nora_net_rate(int series, uint64_t total_bytes) {
    if (series < 0 || series >= kSeries) return 0.0;
    Series &s = g_series[series];
    const double t = now_seconds();

    if (!s.primed) {
        s.last_bytes = total_bytes;
        s.last_time = t;
        s.primed = true;
        return 0.0;
    }

    const double dt = t - s.last_time;
    if (dt < 0.05) return s.smooth;

    const uint64_t delta = total_bytes >= s.last_bytes
        ? total_bytes - s.last_bytes
        : 0;  /* счётчик сбросился — считаем, что трафика не было */

    const double mbps = (static_cast<double>(delta) / dt) / 1048576.0;

    s.last_bytes = total_bytes;
    s.last_time = t;

    const double k = mbps > s.smooth ? 0.55 : 0.25;
    s.smooth += (mbps - s.smooth) * k;

    s.history[s.head] = s.smooth;
    s.head = (s.head + 1) % kCapacity;
    if (s.count < kCapacity) s.count++;

    return s.smooth;
}

int nora_hist_count(int series) {
    if (series < 0 || series >= kSeries) return 0;
    return g_series[series].count;
}

double nora_hist_at(int series, int i) {
    if (series < 0 || series >= kSeries) return 0.0;
    const Series &s = g_series[series];
    if (i < 0 || i >= s.count) return 0.0;
    const int start = (s.head - s.count + kCapacity) % kCapacity;
    return s.history[(start + i) % kCapacity];
}

int nora_hist_capacity(void) { return kCapacity; }

void nora_hist_reset(int series) {
    if (series < 0 || series >= kSeries) return;
    Series &s = g_series[series];
    s.count = 0;
    s.head = 0;
    s.smooth = 0.0;
    s.primed = false;
    std::memset(s.history, 0, sizeof(s.history));
}
