; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s --check-prefixes=CHECK,LINUX
; RUN: opt --cangjie-pipeline -mtriple=x86_64-apple-darwin -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s --check-prefixes=CHECK,DARWIN
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-fold-pow=false -passes='cj-specific-opt<O2>' -verify-each -S %s | FileCheck %s --check-prefix=OFF

; CHECK-LABEL: define double @pow_f64_zero(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: ret double 1.000000e+00
; OFF-LABEL: define double @pow_f64_zero(
; OFF: call double @CJ_CORE_CPow(double %x, double 0.000000e+00)
define double @pow_f64_zero(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 0.0)
  ret double %r
}

; CHECK-LABEL: define double @pow_f64_neg_zero(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: ret double 1.000000e+00
define double @pow_f64_neg_zero(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double -0.0)
  ret double %r
}

; CHECK-LABEL: define double @pow_f64_one(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: ret double %x
define double @pow_f64_one(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 1.0)
  ret double %r
}

; CHECK-LABEL: define double @pow_f64_neg_one(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: %pow.recip = fdiv double 1.000000e+00, %x
; CHECK: ret double %pow.recip
define double @pow_f64_neg_one(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double -1.0)
  ret double %r
}

; CHECK-LABEL: define double @pow_f64_two(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: %pow.sq = fmul double %x, %x
; CHECK: ret double %pow.sq
; OFF-LABEL: define double @pow_f64_two(
; OFF: call double @CJ_CORE_CPow(double %x, double 2.000000e+00)
define double @pow_f64_two(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 2.0)
  ret double %r
}

; Exact IEEE-754 + CJ_CORE_CPow parity for pow(x, 0.5):
; fabs(sqrt(-0.0)) == +0.0, select(x == -Inf, +Inf, ...) == +Inf,
; finite negative x and NaN produce NaN.
; CHECK-LABEL: define double @pow_f64_half_general(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: %pow.sqrt = call double @llvm.sqrt.f64(double %x)
; CHECK: %pow.abs = call double @llvm.fabs.f64(double %pow.sqrt)
; CHECK: %pow.isneginf = fcmp oeq double %x, 0xFFF0000000000000
; CHECK: %pow.sqrt.res = select i1 %pow.isneginf, double 0x7FF0000000000000, double %pow.abs
; CHECK: ret double %pow.sqrt.res
; OFF-LABEL: define double @pow_f64_half_general(
; OFF: call double @CJ_CORE_CPow(double %x, double 5.000000e-01)
define double @pow_f64_half_general(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 5.000000e-01)
  ret double %r
}

; sitofp is never infinity, so -Inf select is elided while fabs stays for -0.0.
; CHECK-LABEL: define double @pow_f64_half_sitofp(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: %f = sitofp i64 %n to double
; CHECK: %pow.sqrt = call double @llvm.sqrt.f64(double %f)
; CHECK: %pow.abs = call double @llvm.fabs.f64(double %pow.sqrt)
; CHECK-NOT: fcmp oeq
; CHECK: ret double %pow.abs
define double @pow_f64_half_sitofp(i64 %n) gc "cangjie" {
  %f = sitofp i64 %n to double
  %r = call double @llvm.pow.f64(double %f, double 5.000000e-01)
  ret double %r
}

; nsz + ninf allows bare llvm.sqrt.
; CHECK-LABEL: define double @pow_f64_half_nsz_ninf(
; CHECK-NOT: @CJ_CORE_CPow
; CHECK: %pow.sqrt = call ninf nsz double @llvm.sqrt.f64(double %x)
; CHECK-NOT: llvm.fabs
; CHECK-NOT: fcmp oeq
; CHECK: ret double %pow.sqrt
define double @pow_f64_half_nsz_ninf(double %x) gc "cangjie" {
  %r = call nsz ninf double @llvm.pow.f64(double %x, double 5.000000e-01)
  ret double %r
}

; Float pow(x, 0.5) and pow(x, 2.0).
; CHECK-LABEL: define float @pow_f32_half(
; CHECK: %pow.sqrt = call float @llvm.sqrt.f32(float %x)
; CHECK: %pow.abs = call float @llvm.fabs.f32(float %pow.sqrt)
; CHECK: %pow.isneginf = fcmp oeq float %x, 0xFFF0000000000000
; CHECK: %pow.sqrt.res = select i1 %pow.isneginf, float 0x7FF0000000000000, float %pow.abs
; CHECK: ret float %pow.sqrt.res
define float @pow_f32_half(float %x) gc "cangjie" {
  %r = call float @llvm.pow.f32(float %x, float 5.000000e-01)
  ret float %r
}

; pow(x, 1.0/3.0) MUST NOT fold to cbrt (differs by 1-2 ULPs on 45/64 SHA-256 primes).
; When x may be negative, keep @CJ_CORE_CPow so even NaN sign bits (toBits) match.
; When x is proven non-negative (uitofp) or exponent is an integer (3.0), Linux GNU
; lowers directly to libm @pow while Darwin keeps @CJ_CORE_CPow.
; CHECK-LABEL: define double @pow_f64_third_general(
; CHECK-NOT: cbrt
; CHECK: call double @CJ_CORE_CPow(double %x, double 0x3FD5555555555555)
define double @pow_f64_third_general(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 0x3FD5555555555555)
  ret double %r
}

; LINUX-LABEL: define double @pow_f64_third_nonneg(
; LINUX-NOT: cbrt
; LINUX-NOT: @CJ_CORE_CPow
; LINUX: call double @pow(double %f, double 0x3FD5555555555555)
; DARWIN-LABEL: define double @pow_f64_third_nonneg(
; DARWIN-NOT: cbrt
; DARWIN: call double @CJ_CORE_CPow(double %f, double 0x3FD5555555555555)
; OFF-LABEL: define double @pow_f64_third_nonneg(
; OFF: call double @CJ_CORE_CPow(double %f, double 0x3FD5555555555555)
define double @pow_f64_third_nonneg(i64 %n) gc "cangjie" {
  %f = uitofp i64 %n to double
  %r = call double @llvm.pow.f64(double %f, double 0x3FD5555555555555)
  ret double %r
}

; LINUX-LABEL: define double @pow_f64_three_int(
; LINUX-NOT: @CJ_CORE_CPow
; LINUX: call double @pow(double %x, double 3.000000e+00)
; DARWIN-LABEL: define double @pow_f64_three_int(
; DARWIN: call double @CJ_CORE_CPow(double %x, double 3.000000e+00)
define double @pow_f64_three_int(double %x) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double 3.0)
  ret double %r
}

; Variable exponent MUST keep @CJ_CORE_CPow on all targets.
; CHECK-LABEL: define double @pow_f64_var(
; CHECK: call double @CJ_CORE_CPow(double %x, double %y)
define double @pow_f64_var(double %x, double %y) gc "cangjie" {
  %r = call double @llvm.pow.f64(double %x, double %y)
  ret double %r
}

; powi(float, i32) exact constant exponents 0, 1, -1, 2 fold; 3 keeps runtime call.
; CHECK-LABEL: define float @powi_f32_two(
; CHECK-NOT: @CJ_CORE_FastPowerFloatInt32
; CHECK: %powi.sq = fmul float %x, %x
; CHECK: ret float %powi.sq
; OFF-LABEL: define float @powi_f32_two(
; OFF: call float @CJ_CORE_FastPowerFloatInt32(float %x, i32 2)
define float @powi_f32_two(float %x) gc "cangjie" {
  %r = call float @llvm.powi.f32.i32(float %x, i32 2)
  ret float %r
}

; CHECK-LABEL: define float @powi_f32_three(
; CHECK: call float @CJ_CORE_FastPowerFloatInt32(float %x, i32 3)
define float @powi_f32_three(float %x) gc "cangjie" {
  %r = call float @llvm.powi.f32.i32(float %x, i32 3)
  ret float %r
}

declare double @llvm.pow.f64(double, double)
declare float @llvm.pow.f32(float, float)
declare float @llvm.powi.f32.i32(float, i32)
