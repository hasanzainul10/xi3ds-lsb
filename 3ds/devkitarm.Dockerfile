# devkitARM with a 32-bit host compiler: LuaJIT's build tools must run on
# the host with the target's pointer size.
FROM devkitpro/devkitarm
RUN apt-get update && apt-get install -y --no-install-recommends gcc-multilib git make python3 \
    && rm -rf /var/lib/apt/lists/*
ENV DEVKITPRO=/opt/devkitpro DEVKITARM=/opt/devkitpro/devkitARM
ENV PATH=/opt/devkitpro/devkitARM/bin:/opt/devkitpro/tools/bin:$PATH
