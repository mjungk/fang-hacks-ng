/*
 * snx_jpeg - grab a single MJPEG frame from the running camera stream.
 *
 * Uses the Sonix "capture path" (m2m = 0): it attaches to the encoder
 * stream that snx_rtsp_server already keeps running and encodes one
 * MJPEG frame.  It never opens the ISP/sensor, so the RTSP stream keeps
 * running untouched.
 *
 * Output is written atomically (tmp file + rename) so a web server never
 * serves a partial JPEG.
 *
 * Exit codes: 0 = frame written, 2 = timeout / no frame, 1 = error.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <signal.h>
#include <sys/stat.h>
#include <linux/videodev2.h>
#include "snx_common.h"
#include "snx_vc_lib.h"
#include "snx_rc_lib.h"

static struct snx_m2m m2m;
static volatile sig_atomic_t stop = 0;

static void onsig(int n)
{
	(void)n;
	stop = 1;
}

static int write_frame(const char *out, const void *buf, size_t len)
{
	char tmp[256];
	snprintf(tmp, sizeof(tmp), "%s.tmp.%d", out, (int)getpid());
	int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0) {
		fprintf(stderr, "snx_jpeg: open %s: %s\n", tmp, strerror(errno));
		return -1;
	}
	const char *p = (const char *)buf;
	size_t done = 0;
	while (done < len) {
		ssize_t w = write(fd, p + done, len - done);
		if (w <= 0) {
			if (w < 0 && errno == EINTR)
				continue;
			fprintf(stderr, "snx_jpeg: write %s: %s\n", tmp, strerror(errno));
			close(fd);
			unlink(tmp);
			return -1;
		}
		done += (size_t)w;
	}
	close(fd);
	if (rename(tmp, out) != 0) {
		fprintf(stderr, "snx_jpeg: rename %s -> %s: %s\n", tmp, out, strerror(errno));
		unlink(tmp);
		return -1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	const char *out = "/tmp/preview.jpg";
	const char *dev = "/dev/video1";
	int W = 960, H = 540, qp = 60, fps = 10, skip = 1, timeout = 5;
	int c;

	while ((c = getopt(argc, argv, "o:d:W:H:q:f:n:t:h")) != -1) {
		switch (c) {
		case 'o': out = optarg; break;
		case 'd': dev = optarg; break;
		case 'W': W = atoi(optarg); break;
		case 'H': H = atoi(optarg); break;
		case 'q': qp = atoi(optarg); break;
		case 'f': fps = atoi(optarg); break;
		case 'n': skip = atoi(optarg); break;
		case 't': timeout = atoi(optarg); break;
		case 'h':
		default:
			fprintf(stderr,
				"Usage: %s [-o out.jpg] [-d /dev/video1] [-W w] [-H h]"
				" [-q qp] [-f fps] [-n skip] [-t sec]\n", argv[0]);
			return (c == 'h') ? 0 : 1;
		}
	}

	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = onsig;
	sigemptyset(&sa.sa_mask);
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGALRM, &sa, NULL);
	alarm((unsigned)(timeout > 0 ? timeout : 1));

	memset(&m2m, 0, sizeof(m2m));
	m2m.isp_fps = 30;
	m2m.m2m_buffers = 2;
	m2m.ds_font_num = 128;
	m2m.scale = 1;
	m2m.codec_fps = fps;
	m2m.width = W;
	m2m.height = H;
	m2m.gop = m2m.isp_fps;
	m2m.codec_fmt = V4L2_PIX_FMT_MJPEG;
	m2m.out_mem = V4L2_MEMORY_USERPTR;
	m2m.m2m = 0;	/* capture path - never touch the ISP */
	m2m.isp_mem = V4L2_MEMORY_MMAP;
	m2m.isp_fmt = V4L2_PIX_FMT_SNX420;
	m2m.qp = qp;
	m2m.dyn_fps_en = 0;
	strcpy(m2m.isp_dev, "/dev/video0");
	strncpy(m2m.codec_dev, dev, sizeof(m2m.codec_dev) - 1);

	int rc = 1;
	int started = 0, inited = 0;
	int got = 0;

	m2m.codec_fd = snx_open_device(m2m.codec_dev);
	if (m2m.codec_fd < 0) {
		fprintf(stderr, "snx_jpeg: open %s failed\n", m2m.codec_dev);
		goto finally;
	}
	if (snx_codec_init(&m2m) != 0) {
		fprintf(stderr, "snx_jpeg: codec init failed\n");
		goto finally;
	}
	inited = 1;
	snx_codec_set_qp(&m2m, V4L2_CID_JPEG_COMPRESSION_QUALITY);
	if (snx_codec_start(&m2m) != 0) {
		fprintf(stderr, "snx_jpeg: codec start failed\n");
		goto finally;
	}
	started = 1;

	while (!stop) {
		int ret = snx_codec_read(&m2m);
		if (ret != 0 && !stop) {
			fprintf(stderr, "snx_jpeg: codec read failed (%d)\n", ret);
			break;
		}
		if (m2m.cap_bytesused != 0) {
			if (skip > 0) {
				skip--;
			} else if (m2m.cap_index >= 0 && m2m.cap_buffers &&
				   m2m.cap_buffers[m2m.cap_index].start &&
				   m2m.cap_bytesused >= 4) {
				if (write_frame(out, m2m.cap_buffers[m2m.cap_index].start,
						(size_t)m2m.cap_bytesused) == 0) {
					got = 1;
					break;
				}
			}
		}
		if (stop)
			break;
		snx_codec_reset(&m2m);
	}

finally:
	alarm(0);
	if (started)
		snx_codec_stop(&m2m);
	if (inited)
		snx_codec_uninit(&m2m);
	if (m2m.codec_fd >= 0)
		close(m2m.codec_fd);
	if (got)
		rc = 0;
	else if (stop)
		rc = 2;
	return rc;
}
