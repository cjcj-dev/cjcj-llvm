; RUN: llc -mtriple=x86_64-unknown-linux-gnu --cangjie-pipeline -verify-machineinstrs < %s | FileCheck %s

; A value above the last representable in-range double saturates to INT64_MAX.
; Unordered sets PF (and CF), so only the parity move selects zero for NaN.
; CHECK-LABEL: signed64:
; CHECK-DAG: cvttsd2si
; CHECK-DAG: ucomisd
; CHECK-NOT: ucomisd
; CHECK: cmov{{a|be}}q
; CHECK-NOT: ucomisd
; CHECK: cmov{{p|np}}q
; CHECK: retq
define i64 @signed64(double %x) gc "cangjie" {
  %r = call i64 @llvm.fptosi.sat.i64.f64(double %x)
  ret i64 %r
}

; Unsigned conversion needs a lower clamp as well.
; CHECK-LABEL: unsigned32:
; CHECK-NOT: cmovpq
; CHECK: cvttsd2si
; CHECK-NOT: cmovpq
; CHECK: retq
define i32 @unsigned32(double %x) gc "cangjie" {
  %r = call i32 @llvm.fptoui.sat.i32.f64(double %x)
  ret i32 %r
}

declare i64 @llvm.fptosi.sat.i64.f64(double)
declare i32 @llvm.fptoui.sat.i32.f64(double)
