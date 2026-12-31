; RUN: opt -passes=instcombine -S < %s | FileCheck %s
; RUN: opt -passes=gvn -S < %s | FileCheck %s

; An integral data layout does not make a moving reference interchangeable
; with an integer during store forwarding or load CSE.
target datalayout = "e-i64:64-p1:64:64"

define i64 @reference_to_int(ptr %slot, ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @reference_to_int(
; CHECK-NOT: ptrtoint
; CHECK: %bits = load i64, ptr %slot
; CHECK-NEXT: ret i64 %bits
  store ptr addrspace(1) %p, ptr %slot, align 8
  %bits = load i64, ptr %slot, align 8
  ret i64 %bits
}

define ptr addrspace(1) @int_to_reference(ptr %slot, i64 %bits) gc "cangjie" {
; CHECK-LABEL: @int_to_reference(
; CHECK-NOT: inttoptr
; CHECK: %p = load ptr addrspace(1), ptr %slot
; CHECK-NEXT: ret ptr addrspace(1) %p
  store i64 %bits, ptr %slot, align 8
  %p = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %p
}

define i64 @load_reference_then_int(ptr %slot) gc "cangjie" {
; CHECK-LABEL: @load_reference_then_int(
; CHECK: load volatile ptr addrspace(1), ptr %slot
; CHECK-NEXT: %bits = load i64, ptr %slot
; CHECK-NEXT: ret i64 %bits
  %p = load volatile ptr addrspace(1), ptr %slot, align 8
  %bits = load i64, ptr %slot, align 8
  ret i64 %bits
}

define ptr addrspace(1) @load_int_then_reference(ptr %slot) gc "cangjie" {
; CHECK-LABEL: @load_int_then_reference(
; CHECK: load volatile i64, ptr %slot
; CHECK-NEXT: %p = load ptr addrspace(1), ptr %slot
; CHECK-NEXT: ret ptr addrspace(1) %p
  %bits = load volatile i64, ptr %slot, align 8
  %p = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %p
}

define i64 @other_gc(ptr %slot, ptr addrspace(1) %p) gc "statepoint-example" {
; CHECK-LABEL: @other_gc(
; CHECK: ptrtoint ptr addrspace(1) %p to i64
  store ptr addrspace(1) %p, ptr %slot, align 8
  %bits = load i64, ptr %slot, align 8
  ret i64 %bits
}

define ptr addrspace(1) @null_reference(ptr %slot) gc "cangjie" {
; CHECK-LABEL: @null_reference(
; CHECK-NOT: load
; CHECK: ret ptr addrspace(1) null
  store i64 0, ptr %slot, align 8
  %p = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %p
}

; The constant-folding fallback and memset forwarding also need the guard.
define ptr addrspace(1) @nonzero_int(ptr %slot) gc "cangjie" {
; CHECK-LABEL: @nonzero_int(
; CHECK: %p = load ptr addrspace(1), ptr %slot
; CHECK-NEXT: ret ptr addrspace(1) %p
  store i64 42, ptr %slot, align 8
  %p = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %p
}

declare void @llvm.memset.p0.i64(ptr, i8, i64, i1 immarg)

define ptr addrspace(1) @nonzero_memset(ptr %slot) gc "cangjie" {
; CHECK-LABEL: @nonzero_memset(
; CHECK: %p = load ptr addrspace(1), ptr %slot
; CHECK-NEXT: ret ptr addrspace(1) %p
  call void @llvm.memset.p0.i64(ptr %slot, i8 1, i64 32, i1 false)
  %p = load ptr addrspace(1), ptr %slot, align 8
  ret ptr addrspace(1) %p
}

define i64 @native_ptr(ptr %slot, ptr %p) gc "cangjie" {
; CHECK-LABEL: @native_ptr(
; CHECK: ptrtoint ptr %p to i64
  store ptr %p, ptr %slot, align 8
  %bits = load i64, ptr %slot, align 8
  ret i64 %bits
}
