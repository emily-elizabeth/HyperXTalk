# The hxtWeb server image: a Linux HyperXTalk engine, the few system
# libraries it needs to start without a display, and hxtWeb itself. One
# image serves any app; the app is a folder mounted at /site.
#
# Built by hxtweb-up.sh. UBUNTU_MIRROR is only for networks that cannot
# reach Ubuntu's own package servers.

FROM --platform=linux/amd64 ubuntu:24.04 AS engine
ARG ENGINE_URL=https://github.com/emily-elizabeth/HyperXTalk/releases/download/0.9.15/HyperXTalk-0.9.15-x86_64.AppImage
ADD ${ENGINE_URL} /tmp/hxt.AppImage
# An AppImage unpacks itself. Blanking its marker bytes lets that work on
# emulated machines too (it is harmless on real ones). From it we keep the
# standalone engine, the libraries it was built against, and the three IDE
# libraries that stacks commonly rely on (the data grid library is a small
# stack plus a folder of scripts beside it), and the extension modules that
# widgets need.
RUN cd /tmp \
 && chmod +x hxt.AppImage \
 && printf '\000\000\000' | dd of=hxt.AppImage bs=1 seek=8 conv=notrunc 2> /dev/null \
 && ./hxt.AppImage --appimage-extract > /dev/null \
 && mkdir -p /opt/hxt/ide \
 && cp squashfs-root/usr/bin/Runtime/Linux/x86-64/Standalone /opt/hxt/engine \
 && cp -a squashfs-root/usr/lib /opt/hxt/lib \
 && cp -a squashfs-root/usr/bin/Extensions /opt/hxt/extensions \
 && cp -a squashfs-root/usr/bin/Runtime/Linux/x86-64/Externals /opt/hxt/externals \
 && cp -a squashfs-root/usr/bin/Toolset/palettes/revdatagridlibrary /opt/hxt/ide/ \
 && cp squashfs-root/usr/bin/Toolset/palettes/revdatagridlibrary.rev \
       squashfs-root/usr/bin/Toolset/libraries/revcommonlibrary.livecodescript \
       squashfs-root/usr/bin/Toolset/libraries/revgeometrylibrary.livecodescript \
       /opt/hxt/ide/ \
 # The app does not run as root, and some builds pack their libraries in a
 # folder only root may read.
 && chmod -R a+rX /opt/hxt

FROM --platform=linux/amd64 ubuntu:24.04
ARG UBUNTU_MIRROR=
# The engine will not start without the X11 client libraries, nor without
# at least one font. No display server is involved. Engines later than
# 0.9.15 are linked against GTK 3, which wants the Wayland client libraries
# and does not bring them along.
RUN if [ -n "$UBUNTU_MIRROR" ]; then \
      sed -i "s|http://archive.ubuntu.com/ubuntu/|$UBUNTU_MIRROR|g; s|http://security.ubuntu.com/ubuntu/|$UBUNTU_MIRROR|g" /etc/apt/sources.list.d/ubuntu.sources; \
    fi \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      libx11-6 libxi6 libxext6 libxfixes3 libxinerama1 libxrender1 \
      libxcb-render0 libxcb-shm0 fontconfig-config fonts-dejavu-core \
      libwayland-client0 libwayland-cursor0 libwayland-egl1 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=engine /opt/hxt /opt/hxt
COPY hxtweb.hyperxtalkscript hxtweb.js serve.hyperxtalkscript /opt/hxtweb/
ENV LD_LIBRARY_PATH=/opt/hxt/lib
# Nothing here needs to be root.
RUN useradd --system --create-home hxtweb \
 && mkdir /home/hxtweb/Documents && chown hxtweb /home/hxtweb/Documents
USER hxtweb
EXPOSE 8765
CMD ["/opt/hxt/engine", "-ui", "/opt/hxtweb/serve.hyperxtalkscript"]
