; REQUIRES: x86-registered-target
; RUN: opt -opaque-pointers -verify -disable-output %s
; RUN: opt -opaque-pointers -passes='cj-ir-verifier,cj-runtime-lowering,verify' -S %s | FileCheck %s --check-prefixes=CHECK,ABI
; RUN: llc -opaque-pointers -print-after=cj-barrier-lowering -o /dev/null %s 2>&1 | FileCheck %s --check-prefixes=ABI,CODEGEN

target datalayout = "e-p:64:64-p1:64:64"
target triple = "x86_64-unknown-linux-gnu"

%Payload = type { i64, ptr addrspace(1) }

declare void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)
declare void @llvm.cj.maybe.local.write.struct.p1.i32(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32)
declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; The second word is a reference, so the tagged inline bitmap has bit 1 set.
; ABI-LABEL: define void @maybe_local(
; ABI: [[SRC:%.*]] = addrspacecast ptr %src to ptr addrspace(1)
; ABI-NEXT: call void @CJ_MCC_MaybeLocalWriteStruct(ptr addrspace(1) %owner, ptr addrspace(1) %dst, i64 16, ptr addrspace(1) [[SRC]], i64 16, ptr inttoptr (i64 -9223372036854775806 to ptr))
; ABI-NEXT: ret void
define void @maybe_local(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !0
  ret void
}

; Demode uses the same runtime entry. AS1 sources already match its signature.
; ABI-LABEL: define void @demode(
; ABI-NEXT: call void @CJ_MCC_MaybeLocalWriteStruct(ptr addrspace(1) %owner, ptr addrspace(1) %dst, i64 16, ptr addrspace(1) %src, i64 16, ptr inttoptr (i64 -9223372036854775806 to ptr))
; ABI-NEXT: ret void
define void @demode(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr addrspace(1) %src) gc "cangjie" {
  call void @llvm.cj.maybe.local.write.struct.p1.i32(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr addrspace(1) %src, i32 16), !AggType !0
  ret void
}

; CHECK-LABEL: define void @ordinary(
; CHECK-NEXT: call void @llvm.cj.gcwrite.struct.p0.i64(
; CODEGEN-LABEL: define void @ordinary(
; CODEGEN: call void @CJ_MCC_WriteStructField(
define void @ordinary(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src, i64 16), !AggType !0
  ret void
}

; CHECK: declare void @CJ_MCC_MaybeLocalWriteStruct(ptr addrspace(1), ptr addrspace(1), i64, ptr addrspace(1), i64, ptr) #[[ATTR:[0-9]+]]
; CHECK: attributes #[[ATTR]] = {{.*}}"gc-leaf-function"

!0 = !{%Payload undef}
