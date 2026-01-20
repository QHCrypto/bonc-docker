FROM debian:12 AS build_frontend
RUN apt-get update && \
    apt-get install -y build-essential cmake ninja-build python3 \
        zlib1g-dev libz3-dev libcap-dev libncurses-dev libsqlite3-dev
WORKDIR /app
COPY ./modules/llvm-project /app/llvm-project
RUN cd /app/llvm-project && \
    cmake -B build -G Ninja \
        -DLLVM_ENABLE_PROJECTS="clang" \
        -DLLVM_TARGETS_TO_BUILD="host" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/install && \
    cmake --build build --target install
COPY ./modules/klee  /app/klee
RUN cd /app/klee && \
    cmake -B build -G Ninja \
        -DENABLE_SYSTEM_TESTS=OFF \
        -DENABLE_UNIT_TESTS=OFF \
        -DENABLE_TCMALLOC=OFF \
        -DLLVM_DIR=/install \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/install && \
    cmake --build build --target install

FROM gurobi/optimizer:11.0.3 AS gurobi

FROM gcc:15-bookworm AS build_backend
RUN apt-get update && \
    apt-get install -y ca-certificates wget ninja-build libboost-program-options-dev libboost-regex-dev nlohmann-json3-dev libcryptominisat5-dev
RUN wget -qO- https://github.com/Kitware/CMake/releases/download/v4.2.1/cmake-4.2.1-linux-x86_64.tar.gz | \
    tar --strip-components=1 -xzf - -C /usr && \
    rm -rf cmake-*
WORKDIR /app
COPY ./modules/bonc .
COPY --from=gurobi /opt/gurobi/linux /opt/gurobi/linux
RUN cmake -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DBoost_USE_STATIC_LIBS=ON \
        -DGUROBI_DIR=/opt/gurobi/linux \
        -DGUROBI_VER=110 \
        -DCMAKE_INSTALL_PREFIX=/install && \
    cmake --build build --target install

FROM oven/bun:1.3 AS build_ui
RUN apt-get update && \
    apt-get install -y build-essential python3
WORKDIR /app
COPY ./modules/bonc-ui .
RUN bun install && bun run build

FROM oven/bun:canary AS bun

FROM gcc:15-bookworm AS runtime
RUN apt-get update && \
    apt-get install -y build-essential python3 libz3-dev libcryptominisat5-dev libgmp-dev
WORKDIR /app
COPY --from=build_frontend /install /opt/bonc
COPY --from=build_backend /install /opt/bonc
COPY --from=build_ui /app/.output .
COPY --from=gurobi /opt/gurobi/linux /opt/gurobi/linux
COPY --from=bun /usr/local/bin/bun /usr/bin/bun
# RUN cd server && bun install --production --force
ENV LD_LIBRARY_PATH="/opt/bonc/lib:/opt/gurobi/linux/lib" \
    KLEE_RUNTIME_LIBRARY_PATH="/opt/bonc/lib/klee/runtime" \
    CLANG_PATH="/opt/bonc/bin/clang" \
    BONC_LIB_PATH="/opt/bonc/include/bonc" \
    BONC_FRONTEND_PATH="/opt/bonc/bin/bonc-frontend" \
    BONC_BACKEND_NM_PATH="/opt/bonc/bin/bonc-backend-nm" \
    BONC_BACKEND_SAT_PATH="/opt/bonc/bin/bonc-backend-sat" \
    BONC_BACKEND_DP_PATH="/opt/bonc/bin/bonc-backend-dp" \
    GRB_LICENSE_FILE="/opt/gurobi.lic"
EXPOSE 3000
CMD ["bun", "server/index.mjs"]
