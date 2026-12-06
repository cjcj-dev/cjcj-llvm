; RUN: opt -opaque-pointers --cangjie-pipeline -passes=instcombine -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"

declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare void @use(ptr)

; Both sides are reference-free allocas: the copy is scalarized.
; CHECK-LABEL: @alloca_i64(
; CHECK-NOT: call void @llvm.memcpy
; CHECK: ret
define void @alloca_i64() {
  %a = alloca i64, align 8
  %b = alloca i64, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; An unknown destination keeps the copy fail-closed.
; CHECK-LABEL: @alloca_to_unknown(
; CHECK: call void @llvm.memcpy
define void @alloca_to_unknown(ptr %dst) {
  %a = alloca i64, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %a, i64 8, i1 false)
  ret void
}

; An unsized generic struct is a dynamic `alloca i8, %size` and may hide a
; managed reference: the 8-byte copy must not become load/store i64.
; CHECK-LABEL: @dynamic_alloca_src(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy
define void @dynamic_alloca_src(i64 %size) {
  %a = alloca i8, i64 %size, align 8
  %b = alloca i64, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; A byte array is an erased payload carrier.
; CHECK-LABEL: @byte_array_src(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy
define void @byte_array_src() {
  %a = alloca [16 x i8], align 8
  %b = alloca i64, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; A wrapped byte array is an erased payload carrier too.
; CHECK-LABEL: @wrapped_byte_array_dst(
; CHECK-NOT: store i64
; CHECK: call void @llvm.memcpy
define void @wrapped_byte_array_dst() {
  %a = alloca i64, align 8
  %b = alloca { [16 x i8] }, align 8
  call void @use(ptr %a)
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}

; An external global has no layout this module can vouch for.
@ext = external global i64, align 8

; CHECK-LABEL: @external_global_src(
; CHECK-NOT: load i64
; CHECK: call void @llvm.memcpy
define void @external_global_src() {
  %b = alloca i64, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr @ext, i64 8, i1 false)
  call void @use(ptr %b)
  ret void
}
