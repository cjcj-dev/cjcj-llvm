; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-disable-partial-ea -S %s | FileCheck %s
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%ObjectLayout = type { i64 }
%Refs = type { i64, ptr addrspace(1) }
%Scalars = type { i64, i64 }

@object.ti = external global %TypeInfo, !RelatedType !0
@global.ref = global ptr addrspace(1) null
@global.refs = global %Refs zeroinitializer
@global.scalars = global %Scalars zeroinitializer

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
declare void @capture(ptr)

define void @store_global_reference() gc "cangjie" {
; CHECK-LABEL: define void @store_global_reference()
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK-NEXT: store ptr addrspace(1) %object, ptr @global.ref
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  store ptr addrspace(1) %object, ptr @global.ref, align 8
  ret void
}

define void @store_global_reference_field() gc "cangjie" {
; CHECK-LABEL: define void @store_global_reference_field()
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK-NEXT: store ptr addrspace(1) %object, ptr getelementptr inbounds (%Refs, ptr @global.refs, i32 0, i32 1)
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  store ptr addrspace(1) %object, ptr getelementptr inbounds (%Refs, ptr @global.refs, i32 0, i32 1), align 8
  ret void
}

define void @store_to_address_without_layout() gc "cangjie" {
; CHECK-LABEL: define void @store_to_address_without_layout()
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK-NEXT: store ptr addrspace(1) %object, ptr inttoptr (i64 4096 to ptr)
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  store ptr addrspace(1) %object, ptr inttoptr (i64 4096 to ptr), align 8
  ret void
}

define void @capture_reference_slot() gc "cangjie" {
; CHECK-LABEL: define void @capture_reference_slot()
; CHECK: %object = call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: store ptr addrspace(1) %object, ptr %slot
; CHECK-NEXT: call void @capture(ptr %slot)
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %slot = alloca ptr addrspace(1), align 8
  store ptr addrspace(1) %object, ptr %slot, align 8
  call void @capture(ptr %slot)
  ret void
}

define i64 @copy_global_scalars() gc "cangjie" {
; CHECK-LABEL: define i64 @copy_global_scalars()
; CHECK: alloca { ptr, %ObjectLayout }, align 8
; CHECK-NOT: call ptr addrspace(1) @CJ_MCC_NewObject
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr {{.*}}, ptr @global.scalars
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr {{.*}}, ptr getelementptr inbounds (%Scalars, ptr @global.scalars, i32 0, i32 1)
; CHECK: ret i64
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)
  %payload = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  %native = addrspacecast ptr addrspace(1) %payload to ptr
  call void @llvm.memcpy.p0.p0.i64(ptr %native, ptr @global.scalars, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %native, ptr getelementptr inbounds (%Scalars, ptr @global.scalars, i32 0, i32 1), i64 8, i1 false)
  %value = load i64, ptr %native, align 8
  ret i64 %value
}

; No argument or managed result seeds the first phase's worklist. The second
; phase still visits these copies and classifies global and constant bases.
define void @scan_global_sources() gc "cangjie" {
; CHECK-LABEL: define void @scan_global_sources()
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr @global.ref, i64 8, i1 false)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr getelementptr inbounds (%Refs, ptr @global.refs, i32 0, i32 1), i64 8, i1 false)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr @global.scalars, i64 8, i1 false)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr getelementptr inbounds (%Scalars, ptr @global.scalars, i32 0, i32 1), i64 8, i1 false)
; CHECK: call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr inttoptr (i64 4096 to ptr), i64 8, i1 false)
; CHECK: ret void
  %local = alloca ptr addrspace(1), align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr @global.ref, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr getelementptr inbounds (%Refs, ptr @global.refs, i32 0, i32 1), i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr @global.scalars, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr getelementptr inbounds (%Scalars, ptr @global.scalars, i32 0, i32 1), i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %local, ptr inttoptr (i64 4096 to ptr), i64 8, i1 false)
  ret void
}

!0 = !{%ObjectLayout undef}
