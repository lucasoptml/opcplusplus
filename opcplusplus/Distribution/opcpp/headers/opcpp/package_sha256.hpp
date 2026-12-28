#pragma once
// Optional. Include this header in the loader or asset tool that uses SHA-256.
#include <opcpp/package_checks.hpp>
#include <algorithm>
#include <stdexcept>
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <bcrypt.h>
#if defined(_MSC_VER)
#pragma comment(lib, "bcrypt.lib")
#endif
#elif defined(__APPLE__)
#include <CommonCrypto/CommonDigest.h>
#else
#include <openssl/evp.h>
#endif

namespace opcpp {
using package_digest = std::array<unsigned char, 32>;

inline package_digest package_sha256(package_bytes bytes) {
    package_digest digest{};
#if defined(_WIN32)
    struct session {
        BCRYPT_ALG_HANDLE algorithm{};
        BCRYPT_HASH_HANDLE hash{};
        ~session() {
            if (hash) BCryptDestroyHash(hash);
            if (algorithm) BCryptCloseAlgorithmProvider(algorithm, 0);
        }
    } state;
    if (BCryptOpenAlgorithmProvider(&state.algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) < 0 ||
        BCryptCreateHash(state.algorithm, &state.hash, nullptr, 0, nullptr, 0, 0) < 0)
        throw std::runtime_error("cannot initialize package SHA-256");
    while (!bytes.empty()) {
        const auto n = static_cast<ULONG>((std::min)(bytes.size(), std::size_t{1} << 30));
        if (BCryptHashData(state.hash, const_cast<PUCHAR>(bytes.data()), n, 0) < 0)
            throw std::runtime_error("cannot hash package");
        bytes = bytes.subspan(n);
    }
    if (BCryptFinishHash(state.hash, digest.data(), static_cast<ULONG>(digest.size()), 0) < 0)
        throw std::runtime_error("cannot finish package SHA-256");
#elif defined(__APPLE__)
    CC_SHA256_CTX state;
    if (!CC_SHA256_Init(&state)) throw std::runtime_error("cannot initialize package SHA-256");
    while (!bytes.empty()) {
        const auto n = static_cast<CC_LONG>((std::min)(bytes.size(), std::size_t{1} << 30));
        if (!CC_SHA256_Update(&state, bytes.data(), n)) throw std::runtime_error("cannot hash package");
        bytes = bytes.subspan(n);
    }
    if (!CC_SHA256_Final(digest.data(), &state)) throw std::runtime_error("cannot finish package SHA-256");
#else
    unsigned int size = 0;
    if (EVP_Digest(bytes.data(), bytes.size(), digest.data(), &size, EVP_sha256(), nullptr) != 1 ||
        size != digest.size()) throw std::runtime_error("cannot hash package");
#endif
    return digest;
}

// The expected digest must come from a trusted source outside the package.
inline package_check require_sha256(package_digest expected) {
    return [expected](package_bytes bytes) { return package_sha256(bytes) == expected; };
}
} // namespace opcpp
