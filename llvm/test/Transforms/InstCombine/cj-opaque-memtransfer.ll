; RUN: opt -opaque-pointers --cangjie-pipeline -passes=instcombine -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"

declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)

; CHECK-LABEL: @unknown(
; CHECK: call void @llvm.memcpy
define void @unknown(ptr %dst, ptr %src) {
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 8, i1 false)
  ret void
}

; Neither address has a declared pointee. The GEP identifies the source slot.
; CHECK-LABEL: @ref_slot(
; CHECK: [[REF:%.*]] = load ptr addrspace(1),
; CHECK: store ptr addrspace(1) [[REF]], ptr %dst
define void @ref_slot(ptr %dst, ptr %base, i64 %idx) {
  %src = getelementptr ptr addrspace(1), ptr %base, i64 %idx
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 8, i1 false)
  ret void
}

; A partial copy of a pointer slot must not become a pointer-sized store.
; CHECK-LABEL: @half_slot(
; CHECK: call void @llvm.memcpy{{.*}}i64 4,
define void @half_slot(ptr %dst, ptr %base, i64 %idx) {
  %src = getelementptr ptr addrspace(1), ptr %base, i64 %idx
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 4, i1 false)
  ret void
}
