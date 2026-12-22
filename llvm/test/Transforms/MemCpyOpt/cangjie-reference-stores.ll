; RUN: opt -passes=memcpyopt -verify-memoryssa -S < %s | FileCheck %s

; Barrier lowering must see every reference stored under the Cangjie GC, so a
; store of a type that contains one must not become a memset, memcpy or memmove.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%ref = type { ptr addrspace(1), i64, ptr addrspace(1), i64 }
%nested = type { i64, [2 x { i64, ptr addrspace(1) }] }
%scalar = type { i64, i64, i64, i64 }

declare void @init(ptr noalias writeonly captures(none)) nounwind memory(argmem: write)
declare void @use(ptr)

define void @null_references(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @null_references(
; CHECK-NOT:     @llvm.mem
; CHECK-COUNT-4: store ptr addrspace(1) null, ptr addrspace(1)
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 16
  %p3 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 24
  store ptr addrspace(1) null, ptr addrspace(1) %p, align 8
  store ptr addrspace(1) null, ptr addrspace(1) %p1, align 8
  store ptr addrspace(1) null, ptr addrspace(1) %p2, align 8
  store ptr addrspace(1) null, ptr addrspace(1) %p3, align 8
  ret void
}

define void @zero_struct(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @zero_struct(
; CHECK-NOT:     @llvm.mem
; CHECK:         store %ref zeroinitializer, ptr addrspace(1) %p
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  store %ref zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @zero_nested(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @zero_nested(
; CHECK-NOT:     @llvm.mem
; CHECK:         store %nested zeroinitializer, ptr addrspace(1) %p
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  store %nested zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @zero_array(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @zero_array(
; CHECK-NOT:     @llvm.mem
; CHECK:         store [4 x ptr addrspace(1)] zeroinitializer, ptr addrspace(1) %p
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  store [4 x ptr addrspace(1)] zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @copy_may_alias(ptr addrspace(1) %dst, ptr addrspace(1) %src) gc "cangjie" {
; CHECK-LABEL: @copy_may_alias(
; CHECK-NOT:     @llvm.mem
; CHECK:         [[V:%.*]] = load %ref, ptr addrspace(1) %src
; CHECK-NEXT:    store %ref [[V]], ptr addrspace(1) %dst
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %v = load %ref, ptr addrspace(1) %src, align 8
  store %ref %v, ptr addrspace(1) %dst, align 8
  ret void
}

define void @copy_noalias(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
; CHECK-LABEL: @copy_noalias(
; CHECK-NOT:     @llvm.mem
; CHECK:         [[V:%.*]] = load %ref, ptr addrspace(1) %src
; CHECK-NEXT:    store %ref [[V]], ptr addrspace(1) %dst
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %v = load %ref, ptr addrspace(1) %src, align 8
  store %ref %v, ptr addrspace(1) %dst, align 8
  ret void
}

; A copy out of the heap needs the read barrier.
define void @copy_heap_to_stack(ptr addrspace(1) %src) gc "cangjie" {
; CHECK-LABEL: @copy_heap_to_stack(
; CHECK-NOT:     @llvm.mem
; CHECK:         [[V:%.*]] = load %ref, ptr addrspace(1) %src
; CHECK-NEXT:    store %ref [[V]], ptr %tmp
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %tmp = alloca %ref, align 8
  %v = load %ref, ptr addrspace(1) %src, align 8
  store %ref %v, ptr %tmp, align 8
  call void @use(ptr %tmp)
  ret void
}

define void @copy_stack_to_heap(ptr addrspace(1) %dst) gc "cangjie" {
; CHECK-LABEL: @copy_stack_to_heap(
; CHECK-NOT:     @llvm.mem
; CHECK:         call void @init(ptr %tmp)
; CHECK-NEXT:    [[V:%.*]] = load %ref, ptr %tmp
; CHECK-NEXT:    store %ref [[V]], ptr addrspace(1) %dst
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %tmp = alloca %ref, align 8
  call void @init(ptr %tmp)
  %v = load %ref, ptr %tmp, align 8
  store %ref %v, ptr addrspace(1) %dst, align 8
  ret void
}

; The memset must not grow over the struct that follows it.
define void @merge_into_memset(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @merge_into_memset(
; CHECK:         call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 16, i1 false)
; CHECK-NOT:     @llvm.mem
; CHECK:         store %ref zeroinitializer, ptr addrspace(1) %p2
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 16
  call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 16, i1 false)
  store %ref zeroinitializer, ptr addrspace(1) %p2, align 8
  ret void
}

; Neither must the scalar stores around a struct be merged across it.
define void @merge_with_scalars(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @merge_with_scalars(
; CHECK-NOT:     @llvm.mem
; CHECK:         store i64 0, ptr addrspace(1) %p
; CHECK-NEXT:    store %ref zeroinitializer, ptr addrspace(1) %p1
; CHECK-NEXT:    store i64 0, ptr addrspace(1) %p5
; CHECK-NOT:     @llvm.mem
; CHECK:         ret void
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %p5 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 40
  store i64 0, ptr addrspace(1) %p, align 8
  store %ref zeroinitializer, ptr addrspace(1) %p1, align 8
  store i64 0, ptr addrspace(1) %p5, align 8
  ret void
}

; Types without references are still optimized under the Cangjie GC.

define void @scalar_stores(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @scalar_stores(
; CHECK-NOT:     store
; CHECK:         call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 32, i1 false)
; CHECK-NEXT:    ret void
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %p2 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 16
  %p3 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 24
  store i64 0, ptr addrspace(1) %p, align 8
  store i64 0, ptr addrspace(1) %p1, align 8
  store i64 0, ptr addrspace(1) %p2, align 8
  store i64 0, ptr addrspace(1) %p3, align 8
  ret void
}

define void @scalar_struct(ptr addrspace(1) %p) gc "cangjie" {
; CHECK-LABEL: @scalar_struct(
; CHECK-NEXT:    call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 32, i1 false)
; CHECK-NEXT:    ret void
  store %scalar zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @scalar_copy(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
; CHECK-LABEL: @scalar_copy(
; CHECK-NEXT:    call void @llvm.memcpy.p1.p1.i64(ptr addrspace(1) align 8 %dst, ptr addrspace(1) align 8 %src, i64 32, i1 false)
; CHECK-NEXT:    ret void
  %v = load %scalar, ptr addrspace(1) %src, align 8
  store %scalar %v, ptr addrspace(1) %dst, align 8
  ret void
}

; So is everything in functions that do not use the Cangjie GC.

define void @no_gc_zero_struct(ptr addrspace(1) %p) {
; CHECK-LABEL: @no_gc_zero_struct(
; CHECK-NEXT:    call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 32, i1 false)
; CHECK-NEXT:    ret void
  store %ref zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @other_gc_zero_struct(ptr addrspace(1) %p) gc "statepoint-example" {
; CHECK-LABEL: @other_gc_zero_struct(
; CHECK-NEXT:    call void @llvm.memset.p1.i64(ptr addrspace(1) align 8 %p, i8 0, i64 32, i1 false)
; CHECK-NEXT:    ret void
  store %ref zeroinitializer, ptr addrspace(1) %p, align 8
  ret void
}

define void @no_gc_copy(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
; CHECK-LABEL: @no_gc_copy(
; CHECK-NEXT:    call void @llvm.memmove.p1.p1.i64(ptr addrspace(1) align 8 %dst, ptr addrspace(1) align 8 %src, i64 32, i1 false)
; CHECK-NEXT:    ret void
  %v = load %ref, ptr addrspace(1) %src, align 8
  store %ref %v, ptr addrspace(1) %dst, align 8
  ret void
}
