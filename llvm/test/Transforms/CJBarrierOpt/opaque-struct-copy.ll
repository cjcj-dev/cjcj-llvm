; RUN: opt -opaque-pointers -passes=cj-barrier-opt -verify-each -S %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"
%Mixed = type { i64, ptr addrspace(1) }
%Payload = type { ptr addrspace(1) }
%Outer = type { i64, %Payload }

declare void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1), ptr addrspace(1), ptr, i64)

; A byval layout proves that the prefix contains no references.
; CHECK-LABEL: define void @prefix(
; CHECK: call void @llvm.memcpy.p1.p0.i64({{.*}}%dst, ptr align 8 %src, i64 8, i1 false)
define void @prefix(ptr addrspace(1) %dst, ptr byval(%Mixed) %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %src, i64 8)
  ret void
}

; A GEP's source layout provides the same evidence for a bare argument.
; The second copy overlaps the reference by one byte.
; CHECK-LABEL: define void @byte_ranges(
; CHECK: call void @llvm.memcpy.p1.p0.i64({{.*}}i64 8, i1 false)
; CHECK: call void @llvm.cj.gcwrite.struct.{{.*}}ptr %first, i64 9)
define void @byte_ranges(ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  %first = getelementptr %Mixed, ptr %src, i32 0, i32 0
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %first, i64 8)
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %first, i64 9)
  ret void
}

; AggType starts at the field address, eight bytes into %Outer.
; CHECK-LABEL: define void @keep_ref(
; CHECK: call void @llvm.cj.gcwrite.struct.{{.*}}ptr %field, i64 8)
define void @keep_ref(ptr addrspace(1) %dst, ptr %src) gc "cangjie" {
  %field = getelementptr %Outer, ptr %src, i32 0, i32 1
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %field, i64 8), !AggType !0
  ret void
}

; An unknown payload, an unresolved explicit layout, and a range extending
; beyond the known object do not prove that a raw copy is safe.
; CHECK-LABEL: define void @unknown(
; CHECK: call void @llvm.cj.gcwrite.struct.{{.*}}ptr %src, i64 8)
; CHECK: call void @llvm.cj.gcwrite.struct.{{.*}}ptr %known, i64 8)
; CHECK: call void @llvm.cj.gcwrite.struct.{{.*}}ptr %known, i64 16)
define void @unknown(ptr addrspace(1) %dst, ptr %src, ptr byval({ i64 }) %known) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %src, i64 8)
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %known, i64 8), !AggType !1
  call void @llvm.cj.gcwrite.struct.p0.i64(ptr addrspace(1) %dst, ptr addrspace(1) %dst, ptr %known, i64 16)
  ret void
}
!0 = !{%Payload undef}
!1 = !{!"Missing"}
