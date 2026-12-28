/*
 * snx_osd - draw the current time/date into the camera picture with the
 * ISP text overlay (/proc/isp/osd).
 *
 * The RTSP server runs ISP -> encoder (M2M), so the ISP hardware blends this
 * text into every frame before encoding: it shows up in the H.264 stream and
 * in the snapshot, and only costs one short /proc write per second.
 *
 * Driver rules (see tools/osd/README.md):
 *  - txt-transparent is an opacity: 0 makes the driver blank every glyph.
 *  - a text line holds 32 characters and the driver does not check this.
 *  - never write /proc/codec/N_h/ds_datastamp, it can oops the kernel.
 *
 * Hardware glyphs are only 16 rows high. To get finer characters, overlay
 * line 0 shows the top halves and line 1 the bottom halves (osd_glyphs.h,
 * made by gen_glyphs.py). In the template the bottom halves are named A..P.
 *
 * Charset: " 0123456789:-/.,"; every other character is drawn as blank.
 *
 * Options (all optional):
 *   -f FMT      strftime format (default "%d/%m/%Y %H:%M:%S")
 *   -c RRGGBB   text color      (default FFFFFF)
 *   -x N        X position, pixels (default 8)
 *   -y N        Y position, pixels (default 8)
 *   -s 1..4     text size, small to very large (default 3)
 *   -0          disable the overlay and exit
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <signal.h>
#include <fcntl.h>
#include <sys/stat.h>
#include "osd_glyphs.h"

static volatile sig_atomic_t stop = 0;
static void onsig(int n) { (void)n; stop = 1; }

static int wstr(const char *path, const char *data)
{
	int fd = open(path, O_WRONLY);
	if (fd < 0) return -1;
	ssize_t r = write(fd, data, strlen(data));
	close(fd);
	return r < 0 ? -1 : 0;
}

static int wbytes(const char *path, const void *data, size_t n)
{
	int fd = open(path, O_WRONLY);
	if (fd < 0) return -1;
	ssize_t r = write(fd, data, n);
	close(fd);
	return r < 0 ? -1 : 0;
}

#define OSD "/proc/isp/osd/0/"
#define OSD_LINE_MAX 32
#define HALF_ROWS 16

static const char CHARS[] = GLYPH_CHARS;

static const struct {
	int width;                      /* glyph width in font pixels */
	const char *mode;               /* driver "size": 1 = 12x16, 2 = 16x16 */
	const unsigned char *font;
	size_t font_len;
	int gain;
} sizes[] = {
	{ 12, "0x1", glyphs_12, sizeof(glyphs_12), 1 },
	{ 16, "0x2", glyphs_16, sizeof(glyphs_16), 1 },
	{ 12, "0x1", glyphs_12, sizeof(glyphs_12), 2 },
	{ 16, "0x2", glyphs_16, sizeof(glyphs_16), 2 },
};

static void wnum(const char *path, const char *fmt, unsigned v)
{
	char b[24];
	snprintf(b, sizeof(b), fmt, v);
	wstr(path, b);
}

static int rnum(const char *path)
{
	char b[24];
	int fd = open(path, O_RDONLY);
	if (fd < 0) return 0;
	ssize_t r = read(fd, b, sizeof(b) - 1);
	close(fd);
	if (r <= 0) return 0;
	b[r] = '\0';
	return (int)strtol(b, NULL, 0);
}

/* Dark outline for bright text and the other way round. */
static unsigned edge_color(unsigned rgb)
{
	unsigned r = (rgb >> 16) & 0xff, g = (rgb >> 8) & 0xff, b = rgb & 0xff;
	return (r * 299 + g * 587 + b * 114) / 1000 >= 96 ? 0x000000 : 0xFFFFFF;
}

static int clamp(int v, int max)
{
	if (v > max) v = max;
	return v < 0 ? 0 : v & ~1;
}

/* Place both halves, keeping the text inside the current picture. */
static void place(int x, int y, int len, int width, int gain)
{
	static int lastx = -1, lasty = -1;
	int w = rnum(OSD "width"), h = rnum(OSD "height");

	if (w > 0 && h > 0) {
		x = clamp(x, w - len * width * gain);
		y = clamp(y, h - 2 * HALF_ROWS * gain);
	}
	if (x == lastx && y == lasty)
		return;
	lastx = x;
	lasty = y;
	wnum(OSD "0/x", "%u", x);
	wnum(OSD "1/x", "%u", x);
	wnum(OSD "0/y", "%u", y);
	wnum(OSD "1/y", "%u", y + HALF_ROWS * gain);
}

static void show(const char *text)
{
	char top[OSD_LINE_MAX + 1], bottom[OSD_LINE_MAX + 1];
	int i;

	for (i = 0; i < OSD_LINE_MAX && text[i]; i++) {
		const char *c = strchr(CHARS, text[i]);
		int n = c ? c - CHARS : 0;
		top[i] = CHARS[n];
		bottom[i] = 'A' + n;
	}
	top[i] = bottom[i] = '\0';
	wstr(OSD "0/txt", top);
	wstr(OSD "1/txt", bottom);
}

static void format_time(char *text, size_t n, const char *fmt, time_t now)
{
	struct tm lt;

	if (now <= 1600000000L) {       /* clock not set yet */
		strcpy(text, "--:--:--");
		return;
	}
	localtime_r(&now, &lt);
	if (strftime(text, n, fmt, &lt) == 0)
		strcpy(text, " ");
	text[OSD_LINE_MAX] = '\0';
}

static void configure(unsigned color, int size)
{
	unsigned edge = edge_color(color);
	char tpl[2 * sizeof(CHARS)];
	size_t i, n = sizeof(CHARS) - 1;

	for (i = 0; i < n; i++) {
		tpl[i] = CHARS[i];
		tpl[n + i] = 'A' + i;
	}
	tpl[2 * n] = '\0';

	wstr(OSD "enable", "0x0");
	wstr(OSD "size", sizes[size].mode);     /* before font: selects its layout */
	wbytes(OSD "font", sizes[size].font, sizes[size].font_len);
	wstr(OSD "template", tpl);
	wstr(OSD "txt-transparent", "0xff");
	wstr(OSD "bgd-transparent", "0x0");
	wnum(OSD "txt-color", "0x%06X", color);
	wnum(OSD "edg-color", "0x%06X", edge);
	/* glyph pixels of value 3 use the background color: smooths the edges */
	wnum(OSD "bgd-color", "0x%06X",
	     ((color >> 1) & 0x7f7f7f) + ((edge >> 1) & 0x7f7f7f));
	wnum(OSD "gain", "%u", sizes[size].gain);
}

int main(int argc, char **argv)
{
	const char *fmt = "%d/%m/%Y %H:%M:%S";
	unsigned color = 0xFFFFFF;
	int posx = 8, posy = 8, size = 3;
	int clear = 0, enabled = 0;
	int c;

	while ((c = getopt(argc, argv, "f:c:x:y:s:0h")) != -1) {
		switch (c) {
		case 'f': fmt = optarg; break;
		case 'c': color = (unsigned)strtoul(optarg, NULL, 16) & 0xFFFFFF; break;
		case 'x': posx = atoi(optarg); break;
		case 'y': posy = atoi(optarg); break;
		case 's': size = atoi(optarg); break;
		case '0': clear = 1; break;
		case 'h':
		default:
			fprintf(stderr,
				"Usage: %s [-f FMT] [-c RRGGBB] [-x px] [-y px] [-s 1..4] [-0]\n",
				argv[0]);
			return (c == 'h') ? 0 : 1;
		}
	}
	if (size < 1 || size > (int)(sizeof(sizes) / sizeof(sizes[0])))
		size = 3;
	size--;

	setenv("LC_ALL", "C", 1);

	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = onsig;
	sigemptyset(&sa.sa_mask);
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);

	if (access(OSD "0/txt", W_OK) != 0) {
		fprintf(stderr, "snx_osd: /proc/isp/osd not available\n");
		return 2;
	}
	if (clear) {
		wstr(OSD "enable", "0x0");
		return 0;
	}

	configure(color, size);

	time_t last = 0;
	while (!stop) {
		time_t now = time(NULL);
		if (now != last) {
			char text[96];
			last = now;
			format_time(text, sizeof(text), fmt, now);
			place(posx, posy, strlen(text), sizes[size].width, sizes[size].gain);
			show(text);
			if (!enabled) {
				usleep(200000);         /* let the driver load the glyphs */
				wstr(OSD "enable", "0x1");
				enabled = 1;
			}
		}
		sleep(1);
	}

	wstr(OSD "enable", "0x0");
	return 0;
}
