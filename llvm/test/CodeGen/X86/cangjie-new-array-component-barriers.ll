; REQUIRES: aarch64-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -stop-after=cj-barrier-lowering < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -start-before=cj-barrier-lowering -verify-machineinstrs -filetype=null %s

; CJ_MCC_NewArray takes its element size from the component TypeInfo, which is
; field 14 of the array TypeInfo. Field 10 is the field offset table. If the
; length is constant and the array is at most 64 KiB, the allocation makes the
; barrier of a store to one of its slots redundant.

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }

@offsets = private constant [1 x i32] zeroinitializer
@Struct8.ti = constant %TypeInfo { ptr null, i8 22, i8 0, i16 1, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }
@Struct24.ti = constant %TypeInfo { ptr null, i8 22, i8 0, i16 1, i32 24, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }
@Class.ti = constant %TypeInfo { ptr null, i8 -128, i8 0, i16 1, i32 24, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }
@Generic.ti = constant %TypeInfo { ptr null, i8 -1, i8 0, i16 1, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }
@External.ti = external constant %TypeInfo
@Array.Struct8.ti = constant %TypeInfo { ptr null, i8 -126, i8 0, i16 1, i32 0, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr @Struct8.ti, ptr null, ptr null, ptr null }
@Array.Struct24.ti = constant %TypeInfo { ptr null, i8 -126, i8 0, i16 1, i32 0, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr @Struct24.ti, ptr null, ptr null, ptr null }
@Array.Class.ti = constant %TypeInfo { ptr null, i8 -126, i8 0, i16 1, i32 0, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr @Class.ti, ptr null, ptr null, ptr null }
@Array.Generic.ti = constant %TypeInfo { ptr null, i8 -126, i8 0, i16 1, i32 0, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr @Generic.ti, ptr null, ptr null, ptr null }
@Array.External.ti = constant %TypeInfo { ptr null, i8 -126, i8 0, i16 1, i32 0, ptr null, i32 0, i8 8, i8 0, i16 0, ptr @offsets, ptr null, ptr null, ptr null, ptr @External.ti, ptr null, ptr null, ptr null }

declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64)

; 16 + 4 * 8 bytes.
; CHECK-LABEL: define ptr addrspace(1) @struct_elements(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @struct_elements(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct8.ti, i64 4, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; The last slot of 16 + 2 * 24 bytes.
; CHECK-LABEL: define ptr addrspace(1) @last_slot(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @last_slot(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct24.ti, i64 2, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 56
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; One slot past 16 + 2 * 24 bytes.
; CHECK-LABEL: define ptr addrspace(1) @past_end(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @past_end(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct24.ti, i64 2, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 64
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; 16 + 8190 * 8 bytes is exactly 64 KiB.
; CHECK-LABEL: define ptr addrspace(1) @largest_bounded(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @largest_bounded(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct8.ti, i64 8190, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; One more element needs a second initialization segment.
; CHECK-LABEL: define ptr addrspace(1) @too_large(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @too_large(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct8.ti, i64 8191, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; Elements of a class type are references, not 24-byte instances.
; CHECK-LABEL: define ptr addrspace(1) @reference_elements(
; CHECK-NOT:   @__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @reference_elements(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Class.ti, i64 8190, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; The length is not a reference slot.
; CHECK-LABEL: define ptr addrspace(1) @length_field(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @length_field(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Struct8.ti, i64 4, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; The size of a generic component is not known here.
; CHECK-LABEL: define ptr addrspace(1) @generic_component(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @generic_component(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.Generic.ti, i64 4, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}

; Neither is the size of a component without an initializer.
; CHECK-LABEL: define ptr addrspace(1) @external_component(
; CHECK:       call {{.*}}@__cj_store_barrier_medium_slow(
; CHECK:       ret ptr addrspace(1)
define ptr addrspace(1) @external_component(ptr addrspace(1) %v) gc "cangjie" {
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArray, i32 2, i32 0, ptr @Array.External.ti, i64 4, i32 0, i32 0)
  %a = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %sp)
  %f = getelementptr i8, ptr addrspace(1) %a, i64 16
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %a, ptr addrspace(1) %f, i32 1)
  ret ptr addrspace(1) %a
}
