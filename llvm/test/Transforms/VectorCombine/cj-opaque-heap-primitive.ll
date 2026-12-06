; REQUIRES: x86-registered-target
; RUN: opt -opaque-pointers --cangjie-pipeline -mtriple=x86_64 -passes=vector-combine -S %s | FileCheck %s

; A primitive element load from a managed array may be widened.
; CHECK-LABEL: @heap_f64(
; CHECK: load <2 x double>, ptr addrspace(1)
define <2 x double> @heap_f64(ptr addrspace(1) align 16 dereferenceable(64) %arr) gc "cangjie" {
  %e = getelementptr inbounds i8, ptr addrspace(1) %arr, i64 16
  %v = load double, ptr addrspace(1) %e, align 16
  %r = insertelement <2 x double> undef, double %v, i32 0
  ret <2 x double> %r
}
