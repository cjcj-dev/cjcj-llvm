; RUN: split-file %s %t
; RUN: not opt -opaque-pointers -verify -disable-output %t/source-as.ll 2>&1 | FileCheck %s --check-prefix=SOURCE
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/layout-size.ll 2>&1 | FileCheck %s --check-prefix=LAYOUT

; SOURCE: Struct barrier source must be in addrspace(0) or addrspace(1).
; LAYOUT: Struct barrier size disagrees with AggType layout.

;--- source-as.ll
declare void @llvm.cj.maybe.local.write.struct.p2.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(2), i64)

define void @bad_source(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr addrspace(2) %src) gc "cangjie" {
  call void @llvm.cj.maybe.local.write.struct.p2.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr addrspace(2) %src, i64 16)
  ret void
}

;--- layout-size.ll
target datalayout = "e-p:64:64-p1:64:64"
%Payload = type { i64, ptr addrspace(1) }

declare void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)

define void @bad_size(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.maybe.local.write.struct.p0.i64(ptr addrspace(1) %owner, ptr addrspace(1) %dst, ptr %src, i64 8), !AggType !0
  ret void
}

!0 = !{%Payload undef}
