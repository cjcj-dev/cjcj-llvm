; RUN: opt -passes=slp-vectorizer -mcpu=skylake-avx512 -S %s | FileCheck %s

; One wide load can replace loads of every other slot if the whole range is
; dereferenceable. The Cangjie GC lowering would apply load barriers to all of
; its elements, including the slots in between that hold plain integers.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

; CHECK-LABEL: @references(
; CHECK-NOT: load <
; CHECK-COUNT-4: load ptr addrspace(1), ptr addrspace(1)
; CHECK-NOT: load <
; CHECK: ret void
define void @references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias align 8 dereferenceable(64) %src) gc "cangjie" {
  %from1 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 16
  %from2 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 32
  %from3 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 48
  %x0 = load ptr addrspace(1), ptr addrspace(1) %src, align 8
  %x1 = load ptr addrspace(1), ptr addrspace(1) %from1, align 8
  %x2 = load ptr addrspace(1), ptr addrspace(1) %from2, align 8
  %x3 = load ptr addrspace(1), ptr addrspace(1) %from3, align 8
  %to1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 8
  %to2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 16
  %to3 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 24
  store ptr addrspace(1) %x0, ptr addrspace(1) %dst, align 8
  store ptr addrspace(1) %x1, ptr addrspace(1) %to1, align 8
  store ptr addrspace(1) %x2, ptr addrspace(1) %to2, align 8
  store ptr addrspace(1) %x3, ptr addrspace(1) %to3, align 8
  ret void
}

; CHECK-LABEL: @references_no_gc(
; CHECK: load <7 x ptr addrspace(1)>
; CHECK: ret void
define void @references_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias align 8 dereferenceable(64) %src) {
  %from1 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 16
  %from2 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 32
  %from3 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 48
  %x0 = load ptr addrspace(1), ptr addrspace(1) %src, align 8
  %x1 = load ptr addrspace(1), ptr addrspace(1) %from1, align 8
  %x2 = load ptr addrspace(1), ptr addrspace(1) %from2, align 8
  %x3 = load ptr addrspace(1), ptr addrspace(1) %from3, align 8
  %to1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 8
  %to2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 16
  %to3 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 24
  store ptr addrspace(1) %x0, ptr addrspace(1) %dst, align 8
  store ptr addrspace(1) %x1, ptr addrspace(1) %to1, align 8
  store ptr addrspace(1) %x2, ptr addrspace(1) %to2, align 8
  store ptr addrspace(1) %x3, ptr addrspace(1) %to3, align 8
  ret void
}

; Integers in the heap can be loaded together with the gaps.
; CHECK-LABEL: @integers(
; CHECK: load <7 x i64>
; CHECK: ret void
define void @integers(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias align 8 dereferenceable(64) %src) gc "cangjie" {
  %from1 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 16
  %from2 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 32
  %from3 = getelementptr inbounds i8, ptr addrspace(1) %src, i64 48
  %x0 = load i64, ptr addrspace(1) %src, align 8
  %x1 = load i64, ptr addrspace(1) %from1, align 8
  %x2 = load i64, ptr addrspace(1) %from2, align 8
  %x3 = load i64, ptr addrspace(1) %from3, align 8
  %to1 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 8
  %to2 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 16
  %to3 = getelementptr inbounds i8, ptr addrspace(1) %dst, i64 24
  store i64 %x0, ptr addrspace(1) %dst, align 8
  store i64 %x1, ptr addrspace(1) %to1, align 8
  store i64 %x2, ptr addrspace(1) %to2, align 8
  store i64 %x3, ptr addrspace(1) %to3, align 8
  ret void
}
