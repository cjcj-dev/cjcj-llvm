; RUN: llc -mtriple=x86_64-unknown-linux-gnux32 -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s

; The array header is 16 bytes for 32-bit pointers too: the length is an i64 at
; offset 8. Barrier elision is disabled on 32-bit architectures, so use x32,
; which has 32-bit pointers on a 64-bit architecture.

@Array.ti = external constant i8

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare ptr addrspace(1) @CJ_MCC_NewObjArray(ptr, i64)

; 16 + 16380 * 4 bytes is exactly 64 KiB.
; CHECK-LABEL: define ptr addrspace(1) @largest_bounded(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @largest_bounded(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewObjArray, i32 2, i32 0, ptr @Array.ti, i64 16380, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; 16 + 16381 * 4 bytes needs a second initialization segment.
; CHECK-LABEL: define ptr addrspace(1) @too_large(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @too_large(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewObjArray, i32 2, i32 0, ptr @Array.ti, i64 16381, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; Offset 8 is the length, not the first element.
; CHECK-LABEL: define ptr addrspace(1) @length_field(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @length_field(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewObjArray, i32 2, i32 0, ptr @Array.ti, i64 4, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}
