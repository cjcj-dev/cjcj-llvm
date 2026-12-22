; RUN: opt -passes=instcombine -S %s | FileCheck %s

; An integer copy of a reference is invisible to the Cangjie GC, so do not turn
; a memcpy or memmove of a reference into an integer load and store.

target datalayout = "e-i64:64-p1:64:64"

%S = type { ptr addrspace(1) }

declare void @use(ptr)

; CHECK-LABEL: @reference_memcpy(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy.p0.p0.i64(
; CHECK-NOT: store i64
; CHECK: ret void
define void @reference_memcpy() gc "cangjie" {
  %a = alloca %S, align 8
  %b = alloca %S, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %b, ptr align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; CHECK-LABEL: @reference_memmove(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memmove.p0.p0.i64(
; CHECK-NOT: store i64
; CHECK: ret void
define void @reference_memmove(ptr %a) gc "cangjie" {
  %b = alloca [2 x %S], align 8
  %b1 = getelementptr inbounds i8, ptr %b, i64 8
  call void @llvm.memmove.p0.p0.i64(ptr align 8 %b1, ptr align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; CHECK-LABEL: @heap_memcpy(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy.p0.p1.i64(
; CHECK: ret void
define void @heap_memcpy(ptr addrspace(1) %a) gc "cangjie" {
  %b = alloca %S, align 8
  call void @llvm.memcpy.p0.p1.i64(ptr align 8 %b, ptr addrspace(1) align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; Copies that cannot hold a whole reference are still simplified.
; CHECK-LABEL: @integer_memcpy(
; CHECK: load i64
; CHECK: store i64
; CHECK: ret void
define void @integer_memcpy() gc "cangjie" {
  %a = alloca i64, align 8
  %b = alloca i64, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %b, ptr align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; CHECK-LABEL: @small_memcpy(
; CHECK: load i32
; CHECK: store i32
; CHECK: ret void
define void @small_memcpy(ptr addrspace(1) %a) gc "cangjie" {
  %b = alloca i32, align 4
  call void @llvm.memcpy.p0.p1.i64(ptr align 4 %b, ptr addrspace(1) align 4 %a, i64 4, i1 false)
  call void @use(ptr %b)
  ret void
}

; CHECK-LABEL: @reference_memcpy_no_gc(
; CHECK: load i64
; CHECK: store i64
; CHECK: ret void
define void @reference_memcpy_no_gc() {
  %a = alloca %S, align 8
  %b = alloca %S, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %b, ptr align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; Slots of an alloca that do not hold a reference can be copied as integers.
; CHECK-LABEL: @integer_field(
; CHECK-NOT: @llvm.memcpy
; CHECK: store i64 {{.*}}, ptr addrspace(1) %dst
; CHECK: ret void
define void @integer_field(ptr addrspace(1) %dst) gc "cangjie" {
  %a = alloca { ptr addrspace(1), i64 }, align 8
  call void @use(ptr %a)
  %field = getelementptr inbounds i8, ptr %a, i64 8
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 8 %dst, ptr align 8 %field, i64 8, i1 false)
  ret void
}

; CHECK-LABEL: @reference_field(
; CHECK-NOT: store i64
; CHECK: call void @llvm.memcpy.p1.p0.i64(
; CHECK: ret void
define void @reference_field(ptr addrspace(1) %dst) gc "cangjie" {
  %a = alloca { i64, ptr addrspace(1) }, align 8
  call void @use(ptr %a)
  %field = getelementptr inbounds i8, ptr %a, i64 8
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 8 %dst, ptr align 8 %field, i64 8, i1 false)
  ret void
}

; The type of a pointer argument does not tell whether its memory holds a
; reference, even if it is not a heap pointer.
; CHECK-LABEL: @argument_to_argument(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy.p0.p0.i64(
; CHECK-NOT: store i64
; CHECK: ret void
define void @argument_to_argument(ptr noalias sret(%S) %dst, ptr noalias %src) gc "cangjie" {
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %src, i64 8, i1 false)
  ret void
}

; CHECK-LABEL: @argument_to_argument_no_gc(
; CHECK: load i64
; CHECK: store i64
; CHECK: ret void
define void @argument_to_argument_no_gc(ptr noalias sret(%S) %dst, ptr noalias %src) {
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %src, i64 8, i1 false)
  ret void
}

; The copy starts at an integer but also covers a part of the reference.
; CHECK-LABEL: @packed_reference(
; CHECK-NOT: store i64
; CHECK: call void @llvm.memcpy.p1.p0.i64(
; CHECK: ret void
define void @packed_reference(ptr addrspace(1) %dst) gc "cangjie" {
  %a = alloca <{ i32, ptr addrspace(1) }>, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 8 %dst, ptr align 8 %a, i64 8, i1 false)
  ret void
}

; An array of bytes can hold anything.
; CHECK-LABEL: @bytes_to_heap(
; CHECK-NOT: store i64
; CHECK: call void @llvm.memcpy.p1.p0.i64(
; CHECK: ret void
define void @bytes_to_heap(ptr addrspace(1) %dst) gc "cangjie" {
  %a = alloca [16 x i8], align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 8 %dst, ptr align 8 %a, i64 8, i1 false)
  ret void
}

; CHECK-LABEL: @heap_to_bytes(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy.p0.p1.i64(
; CHECK: ret void
define void @heap_to_bytes(ptr addrspace(1) %src) gc "cangjie" {
  %a = alloca [16 x i8], align 8
  call void @llvm.memcpy.p0.p1.i64(ptr align 8 %a, ptr addrspace(1) align 8 %src, i64 8, i1 false)
  call void @use(ptr %a)
  ret void
}

; The integer slot shows that the argument does not point to a reference.
; CHECK-LABEL: @integer_field_to_argument(
; CHECK-NOT: @llvm.memcpy
; CHECK: store i64 {{.*}}, ptr %dst
; CHECK: ret void
define void @integer_field_to_argument(ptr %dst) gc "cangjie" {
  %a = alloca { ptr addrspace(1), i64 }, align 8
  call void @use(ptr %a)
  %field = getelementptr inbounds i8, ptr %a, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %dst, ptr align 8 %field, i64 8, i1 false)
  ret void
}

; Two integers next to a reference, as in a string.
; CHECK-LABEL: @integer_fields(
; CHECK-NOT: @llvm.memcpy
; CHECK: store i64 {{.*}}, ptr addrspace(1) %dst
; CHECK: ret void
define void @integer_fields(ptr addrspace(1) %dst) gc "cangjie" {
  %a = alloca { ptr addrspace(1), i32, i32 }, align 8
  call void @use(ptr %a)
  %fields = getelementptr inbounds i8, ptr %a, i64 8
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) align 8 %dst, ptr align 8 %fields, i64 8, i1 false)
  ret void
}

; One slot is an integer, but the other one is a reference.
; CHECK-LABEL: @integer_to_reference_field(
; CHECK-NOT: store i64
; CHECK: call void @llvm.memcpy.p0.p0.i64(
; CHECK: ret void
define void @integer_to_reference_field() gc "cangjie" {
  %a = alloca i64, align 8
  %b = alloca { i64, ptr addrspace(1) }, align 8
  call void @use(ptr %a)
  %field = getelementptr inbounds i8, ptr %b, i64 8
  call void @llvm.memcpy.p0.p0.i64(ptr align 8 %field, ptr align 8 %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}
