; RUN: llc -mtriple=x86_64-unknown-linux-gnux32 -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s --check-prefix=X32 --implicit-check-not='store atomic i64'
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s

; x32 needs the runtime barrier even when the array is small enough for
; elision: the inline colored store would overwrite the following slot.
; X32-LABEL: define ptr addrspace(1) @largest_bounded(
; X32: call void @CJ_MCC_WriteRefField_Strong(
; X32-LABEL: define ptr addrspace(1) @too_large(
; X32: call void @CJ_MCC_WriteRefField_Strong(
; X32-LABEL: define ptr addrspace(1) @length_field(
; X32: call void @CJ_MCC_WriteRefField_Strong(

@Array.ti = external constant i8

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare ptr addrspace(1) @CJ_MCC_NewObjArray(ptr, i64)

; On LP64, 16 + 8190 * 8 bytes is exactly 64 KiB.
; CHECK-LABEL: define ptr addrspace(1) @largest_bounded(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @largest_bounded(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewObjArray, i32 2, i32 0, ptr @Array.ti, i64 8190, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; 16 + 8191 * 8 bytes needs a second initialization segment.
; CHECK-LABEL: define ptr addrspace(1) @too_large(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @too_large(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewObjArray, i32 2, i32 0, ptr @Array.ti, i64 8191, i32 0, i32 0)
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
