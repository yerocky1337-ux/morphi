/* sysmon.c — снимок состояния машины средствами Mach/BSD.
 *
 * Ничего не выдумывает: память и CPU — из Mach, диск — statfs,
 * модель/версия ОС/аптайм — sysctl, сеть и IP — getifaddrs.
 */
#include "nora_core.h"

#include <mach/mach.h>
#include <mach/mach_host.h>
#include <sys/mount.h>          /* statfs (на macOS это sys/mount.h, не sys/statfs.h) */
#include <sys/stat.h>           /* lstat, S_ISDIR */
#include <sys/sysctl.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_var.h>         /* struct if_data */
#include <net/if_dl.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define NORA_GB 1073741824.0
#define NORA_MB 1048576.0

/* Загрузка CPU считается как разница тиков между двумя вызовами. */
static host_cpu_load_info_data_t g_prev_cpu;
static int g_have_prev = 0;
static double g_ram_smooth = 0.0;

/* ─── память ────────────────────────────────────────────────── */

static void sample_memory(nora_snapshot *out) {
    mach_port_t host = mach_host_self();
    vm_size_t page = 0;
    if (host_page_size(host, &page) != KERN_SUCCESS) return;

    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64,
                          (host_info64_t)&vm, &count) != KERN_SUCCESS) {
        return;
    }

    uint64_t total = 0;
    size_t sz = sizeof(total);
    int mib[2] = { CTL_HW, HW_MEMSIZE };
    if (sysctl(mib, 2, &total, &sz, NULL, 0) != 0) return;

    /* Реально свободная память — не только free_count. macOS держит почти всю
       неиспользуемую память в страницах inactive и purgeable как кэш файлов:
       если считать только free, занятость почти всегда показывает ~95-100%,
       хотя памяти хватает. inactive/purgeable — это освобождаемый кэш,
       его учитываем как доступный. */
    double available_pages = (double)vm.free_count
        + (double)vm.inactive_count
        + (double)vm.speculative_count
        + (double)vm.purgeable_count;
    double freeb = available_pages * (double)page;
    out->ram_total_gb = (double)total / NORA_GB;
    out->ram_free_gb = freeb / NORA_GB;
    double used_ratio = out->ram_total_gb > 0
        ? fmax(0.0, out->ram_total_gb - out->ram_free_gb) / out->ram_total_gb : 0.0;
    /* Плавная занятость: свежий замер при каждом тике «дёргается», потому что
       macOS постоянно гоняет кэш (inactive/purgeable). Экспоненциальное
       скользящее среднее сглаживает скачки, не искажая общую картину. */
    g_ram_smooth = g_ram_smooth <= 0.0
        ? used_ratio
        : g_ram_smooth + 0.25 * (used_ratio - g_ram_smooth);
    out->ram_used_gb = out->ram_total_gb * g_ram_smooth;
    out->ram_used_ratio = g_ram_smooth;
}

/* ─── CPU ───────────────────────────────────────────────────── */

static void sample_cpu(nora_snapshot *out) {
    host_cpu_load_info_data_t cur;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO,
                        (host_info_t)&cur, &count) != KERN_SUCCESS) {
        return;
    }
    if (g_have_prev) {
        natural_t d_user   = cur.cpu_ticks[CPU_STATE_USER]   - g_prev_cpu.cpu_ticks[CPU_STATE_USER];
        natural_t d_system = cur.cpu_ticks[CPU_STATE_SYSTEM] - g_prev_cpu.cpu_ticks[CPU_STATE_SYSTEM];
        natural_t d_idle   = cur.cpu_ticks[CPU_STATE_IDLE]   - g_prev_cpu.cpu_ticks[CPU_STATE_IDLE];
        natural_t d_nice   = cur.cpu_ticks[CPU_STATE_NICE]   - g_prev_cpu.cpu_ticks[CPU_STATE_NICE];
        double busy = (double)d_user + (double)d_system + (double)d_nice;
        double all = busy + (double)d_idle;
        out->cpu_load = all > 0 ? busy / all : 0.0;
    }
    g_prev_cpu = cur;
    g_have_prev = 1;
}

/* ─── диск ──────────────────────────────────────────────────── */

static void sample_disk(nora_snapshot *out) {
    struct statfs fs;
    if (statfs("/", &fs) != 0) return;
    double total = (double)fs.f_blocks * (double)fs.f_bsize;
    double freeb = (double)fs.f_bavail * (double)fs.f_bsize;
    out->disk_total_gb = total / NORA_GB;
    out->disk_free_gb = freeb / NORA_GB;
    out->disk_used_gb = (total - freeb) / NORA_GB;
    out->disk_used_ratio = total > 0 ? (total - freeb) / total : 0.0;
}

/* ─── сеть ──────────────────────────────────────────────────── */

static void sample_net(nora_snapshot *out) {
    struct ifaddrs *ifa = NULL;
    if (getifaddrs(&ifa) != 0) return;

    uint64_t rx = 0, tx = 0;

    for (struct ifaddrs *p = ifa; p != NULL; p = p->ifa_next) {
        if (p->ifa_addr == NULL) continue;

        if (p->ifa_addr->sa_family == AF_LINK && p->ifa_data != NULL) {
            struct if_data *d = (struct if_data *)p->ifa_data;
            rx += (uint64_t)d->ifi_ibytes;
            tx += (uint64_t)d->ifi_obytes;
        }
    }
    freeifaddrs(ifa);

    out->net_rx_bytes = rx;
    out->net_tx_bytes = tx;
}

void nora_local_ip(char *buf, int len) {
    if (!buf || len <= 0) return;
    buf[0] = '\0';

    struct ifaddrs *ifa = NULL;
    if (getifaddrs(&ifa) != 0) return;

    /* Сначала ищем Wi-Fi/Ethernet (en*), потом любой не-loopback IPv4. */
    for (int pass = 0; pass < 2 && buf[0] == '\0'; pass++) {
        for (struct ifaddrs *p = ifa; p != NULL; p = p->ifa_next) {
            if (p->ifa_addr == NULL) continue;
            if (p->ifa_addr->sa_family != AF_INET) continue;
            if ((p->ifa_flags & IFF_LOOPBACK) != 0) continue;

            int is_en = (strncmp(p->ifa_name, "en", 2) == 0);
            if (pass == 0 && !is_en) continue;

            struct sockaddr_in *sin = (struct sockaddr_in *)p->ifa_addr;
            if (inet_ntop(AF_INET, &sin->sin_addr, buf, (socklen_t)len) == NULL) {
                buf[0] = '\0';
            }
            break;
        }
    }
    freeifaddrs(ifa);
}

/* ─── модель, версия ОС, аптайм ─────────────────────────────── */

static void sysctl_string(const char *name, char *buf, int len) {
    if (!buf || len <= 0) return;
    buf[0] = '\0';
    size_t sz = (size_t)len;
    if (sysctlbyname(name, buf, &sz, NULL, 0) != 0) {
        buf[0] = '\0';
    } else {
        buf[len - 1] = '\0';
    }
}

void nora_machine_model(char *buf, int len) {
    sysctl_string("hw.model", buf, len);
    if (buf && len > 0 && buf[0] == '\0') {
        snprintf(buf, (size_t)len, "%s", "Mac");
    }
}

void nora_os_version(char *buf, int len) {
    sysctl_string("kern.osproductversion", buf, len);
    if (buf && len > 0 && buf[0] == '\0') {
        struct utsname u;
        if (uname(&u) == 0) snprintf(buf, (size_t)len, "%s", u.release);
    }
}

void nora_hostname(char *buf, int len) {
    if (!buf || len <= 0) return;
    buf[0] = '\0';
    if (gethostname(buf, (size_t)len) != 0) buf[0] = '\0';
    buf[len - 1] = '\0';
    /* «MacBook-Pro.local» → «MacBook-Pro» */
    char *dot = strchr(buf, '.');
    if (dot) *dot = '\0';
}

static double uptime_seconds(void) {
    struct timeval boot;
    size_t sz = sizeof(boot);
    int mib[2] = { CTL_KERN, KERN_BOOTTIME };
    if (sysctl(mib, 2, &boot, &sz, NULL, 0) != 0) return 0;
    struct timeval now;
    if (gettimeofday(&now, NULL) != 0) return 0;
    return (double)(now.tv_sec - boot.tv_sec);
}

void nora_uptime_text(char *buf, int len) {
    if (!buf || len <= 0) return;
    double s = uptime_seconds();
    int days = (int)(s / 86400.0);
    int hours = (int)((s - days * 86400) / 3600.0);
    int mins = (int)((s - days * 86400 - hours * 3600) / 60.0);
    if (days > 0) {
        snprintf(buf, (size_t)len, "%d д %d ч %d мин", days, hours, mins);
    } else if (hours > 0) {
        snprintf(buf, (size_t)len, "%d ч %d мин", hours, mins);
    } else {
        snprintf(buf, (size_t)len, "%d мин", mins);
    }
}

/* ─── снимок ────────────────────────────────────────────────── */

void nora_sample(nora_snapshot *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    sample_memory(out);
    sample_cpu(out);
    sample_disk(out);
    sample_net(out);
    out->uptime_seconds = uptime_seconds();
}

/* ─── обход каталогов ───────────────────────────────────────── */

static double dir_size_rec(const char *path, int depth) {
    if (depth > 12) return 0;
    DIR *d = opendir(path);
    if (!d) return 0;

    double sum = 0;
    struct dirent *e;
    char child[4096];
    while ((e = readdir(d)) != NULL) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        int n = snprintf(child, sizeof(child), "%s/%s", path, e->d_name);
        if (n <= 0 || n >= (int)sizeof(child)) continue;

        struct stat st;
        if (lstat(child, &st) != 0) continue;       /* симлинки не разворачиваем */
        if (S_ISDIR(st.st_mode)) {
            sum += dir_size_rec(child, depth + 1);
        } else if (S_ISREG(st.st_mode)) {
            sum += (double)st.st_size;
        }
    }
    closedir(d);
    return sum;
}

double nora_dir_size_mb(const char *path) {
    if (!path) return -1;
    DIR *d = opendir(path);
    if (!d) return -1;
    closedir(d);
    return dir_size_rec(path, 0) / NORA_MB;
}

static long long clear_rec(const char *path, int depth) {
    if (depth > 12) return 0;
    DIR *d = opendir(path);
    if (!d) return 0;

    long long freed = 0;
    struct dirent *e;
    char child[4096];
    while ((e = readdir(d)) != NULL) {
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        int n = snprintf(child, sizeof(child), "%s/%s", path, e->d_name);
        if (n <= 0 || n >= (int)sizeof(child)) continue;

        struct stat st;
        if (lstat(child, &st) != 0) continue;

        if (S_ISDIR(st.st_mode)) {
            freed += clear_rec(child, depth + 1);
            if (rmdir(child) == 0) freed += 0;
        } else {
            long long sz = (long long)st.st_size;
            if (unlink(child) == 0) freed += sz;    /* занятый файл просто не удалится */
        }
    }
    closedir(d);
    return freed;
}

long long nora_clear_dir(const char *path) {
    if (!path) return -1;
    DIR *d = opendir(path);
    if (!d) return -1;
    closedir(d);
    return clear_rec(path, 0);
}
