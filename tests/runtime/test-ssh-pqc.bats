#!/usr/bin/env bats

setup() {
    skip "Waiting for OpenSSH support for the required PQC algorithms"
}

@test "OpenSSH client supports ML-KEM post-quantum key exchange" {
    algorithms=$(ssh -Q kex)
    grep -Fxq 'mlkem768x25519-sha256' <<< "$algorithms"
}

@test "OpenSSH client supports ML-DSA post-quantum hybrid signatures" {
    algorithms=$(ssh -Q key)
    grep -Fxq 'ssh-mldsa44-ed25519' <<< "$algorithms"
}
