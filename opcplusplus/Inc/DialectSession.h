#pragma once

// Linux opt-in for opcplusplusFTL. The ordinary compiler remains one-shot.
// A short-lived, read-only parent holds the parsed dialect. Each request
// forks a private copy before any script or output state can be mutated.
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <poll.h>
#include <fcntl.h>
#include <cerrno>
#include <cstring>
#include <iostream>

class DialectSession {
    sockaddr_un address{};
    socklen_t length = 0;
    std::filesystem::path root;
    std::string leaf;

    static bool SameOwner(int fd) {
        ucred peer{};
        socklen_t n = sizeof(peer);
        return !getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &n) && peer.uid == geteuid();
    }
    static bool ValidLeaf(const std::string& name) {
        return name.size() == 10 && name.substr(0, 4) == "gen-" &&
            name.find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ", 4)
                == std::string::npos;
    }
    static void Detach(int listener) {
        if (setsid() < 0) _exit(0);
        int blank = open("/dev/null", O_RDWR);
        if (blank < 0) _exit(0);
        for (int i=0; i<3; ++i) if (dup2(blank, i) < 0) _exit(0);
        if (dup2(listener, 3) < 0) _exit(0);
#ifdef SYS_close_range
        if (syscall(SYS_close_range, 4u, ~0u, 0) == 0) return;
#endif
        const long limit = sysconf(_SC_OPEN_MAX);
        for (long i=4; i<limit; ++i) close(i);
    }

public:
    DialectSession(const opParameters& p, bool single) {
        const char* key = std::getenv("OPCPP_FTL_SESSION");
        if (opIncludePaths::recording || !key || !single || !p.NormalMode || !p.Silent || !p.Force || p.GlobMode) return;
        opIncludePaths::trackMisses = true;
        if (std::strlen(key) != 64 || std::strspn(key, "abcdef0123456789") != 64) return;
        const std::filesystem::path out(p.GeneratedDirectory.GetString());
        root = out.parent_path();
        leaf = out.filename().string();
        if (!root.is_absolute() || !ValidLeaf(leaf)) return;
        // Abstract Unix socket, user-local, no filesystem entry or TCP listener.
        address.sun_family = AF_UNIX;
        std::string id = "opcpp-" + std::to_string(geteuid()) + "-" + key;
        std::memcpy(address.sun_path + 1, id.data(), id.size());
        length = offsetof(sockaddr_un, sun_path) + 1 + id.size();
        opIncludePaths::recording = true;
    }

    void TryReuse() const {
        if (!length) return;
        int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        if (fd < 0) return;
        if (connect(fd, reinterpret_cast<const sockaddr*>(&address), length) || !SameOwner(fd) ||
            send(fd, leaf.data(), leaf.size(), MSG_NOSIGNAL) != ssize_t(leaf.size())) {
            close(fd);
            return;
        }
        // Only a six-character build directory suffix varies. A miss is
        // reported before the worker writes anything in the destination.
        char reply;
        if (recv(fd, &reply, 1, MSG_WAITALL) != 1 || reply != 'H') {
            close(fd);
            return;
        }
        std::string log;
        char block[4096];
        for (;;) {
            ssize_t n = read(fd, block, sizeof(block));
            if (n > 0) log.append(block, n);
            else if (n == 0 || errno != EINTR) break;
        }
        close(fd);
        if (log.empty()) _exit(1);
        char status = log.back();
        log.pop_back();
        std::fputs("opcplusplus: parsed dialect hit\n", stderr);
        std::fwrite(log.data(), 1, log.size(), stderr);
        std::fflush(stderr);
        _exit(status == '0' ? 0 : 1);
    }

    // Returns true only in the newly forked compilation, never in the
    // resident parent. Unsupported hosts and busy starts simply build cold.
    bool SaveParsed() const {
        if (!length) return false;
        opIncludePaths::recording = false;
        if (opIncludePaths::inputs.empty()) return false;
        int listener = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        if (listener < 0) return false;
        if (bind(listener, reinterpret_cast<const sockaddr*>(&address), length) || listen(listener, 8)) {
            close(listener);
            return false;
        }
        std::cout.flush();
        std::cerr.flush();
        std::fflush(nullptr);
        pid_t parent = fork();
        if (parent != 0) {
            close(listener);
            if (parent > 0) std::fputs("opcplusplus: parsed dialect stored\n", stderr);
            return false;
        }
        Detach(listener);
        listener = 3;
        for (;;) {
            pollfd ready{listener, POLLIN, 0};
            if (poll(&ready, 1, 60000) <= 0) _exit(0);
            int fd = accept4(listener, nullptr, nullptr, SOCK_CLOEXEC);
            if (fd < 0) _exit(0);
            timeval timeout{2,0};
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
            char request[10];
            if (!SameOwner(fd) || recv(fd, request, sizeof(request), MSG_WAITALL) != sizeof(request)
                || !ValidLeaf(std::string(request, sizeof(request)))) {
                close(fd);
                continue;
            }
            std::filesystem::path out = root / std::string(request, sizeof(request));
            std::error_code ec;
            if (!std::filesystem::is_directory(std::filesystem::symlink_status(out,ec)) || ec ||
                !opIncludePaths::DialectCurrent()) {
                close(listener);
                send(fd, "M", 1, MSG_NOSIGNAL);
                _exit(0);
            }
            if (send(fd, "H", 1, MSG_NOSIGNAL) != 1) { close(fd); continue; }
            pid_t child = fork();
            if (child == 0) {
                close(listener);
                if (dup2(fd, 1) < 0 || dup2(fd, 2) < 0) _exit(1);
                close(fd);
                auto& params = opParameters::GetWritable();
                params.GeneratedDirectory = opString(out.string());
                for (size_t i=1; i<params.Params.size(); ++i)
                    if (params.Params[i-1].GetString() == "-gd") params.Params[i] = out.string();
                return true;
            }
            int status = -1;
            if (child > 0) while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
            send(fd, status == 0 ? "0" : "1", 1, MSG_NOSIGNAL);
            close(fd);
        }
    }
};
