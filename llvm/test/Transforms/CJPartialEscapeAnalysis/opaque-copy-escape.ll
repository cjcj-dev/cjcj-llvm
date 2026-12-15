; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Scalar = type { i64 }
%Ref = type { ptr addrspace(1) }
%Pair = type { %Scalar, %Ref }

@object.ti = external global %TypeInfo, !RelatedType !0

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; Copy only the scalar part of an alloca containing a managed reference.
define void @copy_scalar_prefix(ptr %out) gc "cangjie" {
; CHECK-LABEL: define void @copy_scalar_prefix(
; CHECK: alloca { ptr, %Scalar }, align 8
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: call void @llvm.memcpy.p0.p0.i64
; CHECK: ret void
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %local = alloca %Pair, align 8
  %scalar = getelementptr inbounds %Pair, ptr %local, i32 0, i32 0
  %reference = getelementptr inbounds %Pair, ptr %local, i32 0, i32 1
  store i64 42, ptr %scalar, align 8
  store ptr addrspace(1) %object, ptr %reference, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %scalar, i64 8, i1 false)
  ret void
}

; The barrier copies the reference at the alloca's nonzero offset.
define void @copy_reference_field(ptr addrspace(1) %heap) gc "cangjie" {
; CHECK-LABEL: define void @copy_reference_field(
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: store ptr addrspace(1) %object, ptr %reference
; CHECK: call void @llvm.cj.gcwrite.struct.p0.i64
; CHECK: ret void
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %local = alloca %Pair, align 8
  %reference = getelementptr inbounds %Pair, ptr %local, i32 0, i32 1
  store ptr addrspace(1) %object, ptr %reference, align 8
  %out = getelementptr inbounds i8, ptr addrspace(1) %heap, i64 8
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %heap, ptr addrspace(1) %out, ptr %reference, i64 8)
  ret void
}

; A GEP supplies the layout missing from the array argument's type.
define void @copy_scalar_with_gep_type(ptr %in) gc "cangjie" {
; CHECK-LABEL: define void @copy_scalar_with_gep_type(
; CHECK: alloca { ptr, %Scalar }, align 8
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: call void @llvm.memcpy.p0.p0.i64
; CHECK: ret void
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %local = alloca %Pair, align 8
  %reference = getelementptr inbounds %Pair, ptr %local, i32 0, i32 1
  store ptr addrspace(1) %object, ptr %reference, align 8
  %source = getelementptr inbounds %Scalar, ptr %in, i64 1
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr %source, i64 8, i1 false)
  ret void
}

; Without the GEP, the source has no layout. The copy conservatively escapes
; the information held in the destination, including the managed reference.
define void @copy_unknown_layout(ptr %in) gc "cangjie" {
; CHECK-LABEL: define void @copy_unknown_layout(
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti,
; CHECK: store ptr addrspace(1) %object, ptr
; CHECK: call void @llvm.memcpy.p0.p0.i64
; CHECK: ret void
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %local = alloca %Pair, align 8
  %reference = getelementptr inbounds %Pair, ptr %local, i32 0, i32 1
  store ptr addrspace(1) %object, ptr %reference, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr %in, i64 8, i1 false)
  ret void
}

!0 = !{%Scalar undef}
