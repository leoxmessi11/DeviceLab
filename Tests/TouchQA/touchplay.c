/* touchplay: writes one specified touch stroke into a Linux touchscreen device, each sample at its specified time.
 *
 *   touchplay /dev/input/eventN [pressure]      < lines of "t_ms x y"         (one finger)
 *   touchplay /dev/input/eventN pressure 2      < lines of "t_ms x0 y0 x1 y1" (two fingers, slots 0 and 1)
 *   (x, y already in the device's own number range)
 *
 * The first line is the finger down, the last the finger up. Times are from the start of the stroke and are kept with
 * an absolute clock (no drift). Same events as Android's sendevent (Linux multi-touch protocol B), but in one process,
 * so the timing written is the timing specified. Built static on the runner (gcc -static) and pushed to the emulator.
 * It is a test tool: it moves no finger of anyone's and the lab labels every stroke it writes.
 */
#include <sched.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int fd;
static struct input_event buf[24];
static int nbuf;

static void ev(int type, int code, int value) {
    memset(&buf[nbuf], 0, sizeof buf[0]);
    buf[nbuf].type = type; buf[nbuf].code = code; buf[nbuf].value = value;
    nbuf++;
}
static void flush(void) {
    if (write(fd, buf, sizeof buf[0] * nbuf) < 0) { perror("write"); exit(2); }
    nbuf = 0;
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: touchplay /dev/input/eventN [pressure] < 't_ms x y' lines\n"); return 1; }
    int pressure = argc > 2 ? atoi(argv[2]) : -1;
    fd = open(argv[1], O_WRONLY);
    if (fd < 0) { perror(argv[1]); return 1; }
    int two = argc > 3 && atoi(argv[3]) == 2;
    static double t[100000]; static int x[100000], y[100000], x2[100000], y2[100000];
    int n = 0;
    if (two) while (n < 100000 && scanf("%lf %d %d %d %d", &t[n], &x[n], &y[n], &x2[n], &y2[n]) == 5) n++;
    else while (n < 100000 && scanf("%lf %d %d", &t[n], &x[n], &y[n]) == 3) n++;
    if (n < 1) { fprintf(stderr, "no points\n"); return 1; }
    /* The emulator's own programs (Chrome drawing in software) compete for its processors. Ask for real-time
       priority so a sample is not held back by them; without root this fails and the writer runs as before. */
    struct sched_param sp; sp.sched_priority = 50;
    int rt = sched_setscheduler(0, SCHED_FIFO, &sp) == 0;
    mlockall(MCL_CURRENT | MCL_FUTURE);
    struct timespec start, at;
    long long late_max = 0, gap_excess = 0, prev_act = 0;
    int gap_at = 0;
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (int k = 0; k < n; k++) {
        long long ns = (long long)(t[k] * 1e6);
        at.tv_sec = start.tv_sec + (start.tv_nsec + ns) / 1000000000LL;
        at.tv_nsec = (start.tv_nsec + ns) % 1000000000LL;
        clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &at, NULL);
        if (k == 0) {
            ev(EV_ABS, ABS_MT_SLOT, 0); ev(EV_ABS, ABS_MT_TRACKING_ID, 7);
            ev(EV_ABS, ABS_MT_POSITION_X, x[k]); ev(EV_ABS, ABS_MT_POSITION_Y, y[k]);
            if (pressure >= 0) ev(EV_ABS, ABS_MT_PRESSURE, pressure);
            if (two) {
                ev(EV_ABS, ABS_MT_SLOT, 1); ev(EV_ABS, ABS_MT_TRACKING_ID, 8);
                ev(EV_ABS, ABS_MT_POSITION_X, x2[k]); ev(EV_ABS, ABS_MT_POSITION_Y, y2[k]);
                if (pressure >= 0) ev(EV_ABS, ABS_MT_PRESSURE, pressure);
            }
            ev(EV_KEY, BTN_TOUCH, 1); ev(EV_SYN, SYN_REPORT, 0);
        } else if (two) {
            ev(EV_ABS, ABS_MT_SLOT, 0); ev(EV_ABS, ABS_MT_POSITION_X, x[k]); ev(EV_ABS, ABS_MT_POSITION_Y, y[k]);
            ev(EV_ABS, ABS_MT_SLOT, 1); ev(EV_ABS, ABS_MT_POSITION_X, x2[k]); ev(EV_ABS, ABS_MT_POSITION_Y, y2[k]);
            ev(EV_SYN, SYN_REPORT, 0);
        } else {
            ev(EV_ABS, ABS_MT_POSITION_X, x[k]); ev(EV_ABS, ABS_MT_POSITION_Y, y[k]); ev(EV_SYN, SYN_REPORT, 0);
        }
        flush();
        /* how late this sample really went out, for the lab's records (it does not change what is written) */
        struct timespec nowt; clock_gettime(CLOCK_MONOTONIC, &nowt);
        long long act = (nowt.tv_sec - start.tv_sec) * 1000000LL + (nowt.tv_nsec - start.tv_nsec) / 1000;
        long long late = act - (long long)(t[k] * 1000);
        if (late > late_max) late_max = late;
        if (k > 0) { long long ex = (act - prev_act) - (long long)((t[k] - t[k - 1]) * 1000); if (ex > gap_excess) { gap_excess = ex; gap_at = k; } }
        prev_act = act;
    }
    if (two) { ev(EV_ABS, ABS_MT_SLOT, 1); ev(EV_ABS, ABS_MT_TRACKING_ID, -1); ev(EV_ABS, ABS_MT_SLOT, 0); }
    ev(EV_ABS, ABS_MT_TRACKING_ID, -1); ev(EV_KEY, BTN_TOUCH, 0); ev(EV_SYN, SYN_REPORT, 0);
    flush();
    { struct timespec nowt; clock_gettime(CLOCK_MONOTONIC, &nowt);
      long long act = (nowt.tv_sec - start.tv_sec) * 1000000LL + (nowt.tv_nsec - start.tv_nsec) / 1000;
      printf("timing samples=%d late_max_us=%lld gap_excess_max_us=%lld last_move_to_up_us=%lld rt=%d samples_after_gap=%d\n", n, late_max, gap_excess, act - prev_act, rt, n - gap_at); }
    close(fd);
    return 0;
}
