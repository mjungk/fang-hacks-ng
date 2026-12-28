# Build environment for build.sh. It does not contain the SONiX SDK.
FROM --platform=linux/amd64 debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      gcc libc6-dev make patch libc6-i386 lib32stdc++6 lib32z1 \
 && rm -rf /var/lib/apt/lists/*

ENV HOME=/tmp
WORKDIR /project
CMD ["./tools/rtsp-server/build.sh"]
