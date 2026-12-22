; RUN: opt < %s -passes=dse -enable-dse-initializes-attr-improvement=true -S | FileCheck %s

; A callee that initializes a stack slot can reach a safepoint before it writes
; the slot. The Cangjie GC then scans the slot, so DSE must keep the caller's
; zeroing when the slot can hold GC pointers.

%S = type { i64, ptr addrspace(1) }
%P = type { i64, i64 }

declare void @init(ptr noalias writable captures(none) initializes((0, 16))) nounwind
declare void @init_ptr(ptr noalias writable captures(none) initializes((0, 8))) nounwind
declare void @use(ptr)

; CHECK-LABEL: @gc_slot(
; CHECK: call void @llvm.memset.p0.i64(ptr {{.*}}%a, i8 0, i64 16, i1 false)
; CHECK-NEXT: call void @init(
define void @gc_slot() gc "cangjie" {
  %a = alloca %S
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call void @init(ptr %a)
  call void @use(ptr %a)
  ret void
}

; CHECK-LABEL: @gc_slot_store(
; CHECK: store ptr addrspace(1) null, ptr %a
; CHECK-NEXT: call void @init_ptr(
define void @gc_slot_store() gc "cangjie" {
  %a = alloca ptr addrspace(1)
  store ptr addrspace(1) null, ptr %a
  call void @init_ptr(ptr %a)
  call void @use(ptr %a)
  ret void
}

; Raw storage does not show whether it holds GC pointers.
; CHECK-LABEL: @raw_slot(
; CHECK: call void @llvm.memset.p0.i64(
; CHECK-NEXT: call void @init(
define void @raw_slot() gc "cangjie" {
  %a = alloca [16 x i8], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call void @init(ptr %a)
  call void @use(ptr %a)
  ret void
}

; Without GC pointers the zeroing is still dead.
; CHECK-LABEL: @plain_slot(
; CHECK-NOT: @llvm.memset
; CHECK: call void @init(
define void @plain_slot() gc "cangjie" {
  %a = alloca %P
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call void @init(ptr %a)
  call void @use(ptr %a)
  ret void
}

; CHECK-LABEL: @no_gc(
; CHECK-NOT: @llvm.memset
; CHECK: call void @init(
define void @no_gc() {
  %a = alloca %S
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call void @init(ptr %a)
  call void @use(ptr %a)
  ret void
}
