; RUN: opt -opaque-pointers -passes='verify<safepoint-ir>' -safepoint-ir-verifier-print-only -disable-output %s 2>&1 | FileCheck %s

declare void @poll()
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; The verifier must distinguish an address computed at runtime from null.
; CHECK: Verifying gc pointers in function: stale
; CHECK-NEXT: Illegal use of unrelocated value found!
; CHECK-NEXT: Def:   %heap = inttoptr i64 %address to ptr addrspace(1)
; CHECK-NEXT: Use:   ret ptr addrspace(1) %heap
define ptr addrspace(1) @stale(i64 %address) gc "statepoint-example" {
  %heap = inttoptr i64 %address to ptr addrspace(1)
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  ret ptr addrspace(1) %heap
}

; CHECK: No illegal uses found by SafepointIRVerifier in: native
define ptr @native(i64 %address) gc "statepoint-example" {
  %slot = inttoptr i64 %address to ptr
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  ret ptr %slot
}

; CHECK: No illegal uses found by SafepointIRVerifier in: constant_address
define ptr addrspace(1) @constant_address() gc "statepoint-example" {
  %constant = inttoptr i64 8 to ptr addrspace(1)
  %tok = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @poll, i32 0, i32 0, i32 0, i32 0)
  ret ptr addrspace(1) %constant
}
