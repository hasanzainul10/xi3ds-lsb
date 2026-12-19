# 32-bit x86 build of the servers, for measuring memory on a 32-bit target
# before building for the 3DS.
FROM i386/alpine:3.22
RUN apk --update-cache add bash binutils-dev cmake g++ git linux-headers \
    luajit-dev luajit make mariadb-dev mariadb-connector-c openssl-dev \
    python3 python3-dev samurai zeromq-dev zlib-dev tini py3-pymysql sqlite
WORKDIR /server
CMD ["/bin/bash"]
