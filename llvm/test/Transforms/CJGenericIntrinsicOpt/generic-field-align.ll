; RUN: opt -passes=cj-generic-intrinsic-opt -S < %s | FileCheck %s
;
; cj.gcread.generic reads from, and cj.gcwrite.generic writes to, a field (or
; array element) pointer inside the object, not the payload start of a boxed
; value. When these barriers are lowered to memcpy only the boxed payload may
; claim the alignment of the 8-byte object start. The field side is only as
; aligned as its constant offset from the object base allows; without such an
; offset nothing beyond the provable alignment may be claimed. Claiming align 8
; for a field at offset 12 or 9 is undefined behaviour and lets strict-alignment
; targets (e.g. ARM32 LDRD/NEON) fault on the misaligned copy.

target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

; CHECK-LABEL: define void @read_field_off12(
; CHECK: %[[D:.*]] = getelementptr i8, i8 addrspace(1)* %dst, i32 8
; CHECK: call void @llvm.memcpy.p1i8.p1i8.i32(i8 addrspace(1)* align 8 %[[D]], i8 addrspace(1)* align 4 %field, i32 4, i1 false)
; CHECK-NOT: llvm.cj.gcread.generic
define void @read_field_off12() gc "cangjie" {
  %d = alloca [24 x i8], align 8
  %o = alloca [32 x i8], align 8
  %dp = bitcast [24 x i8]* %d to i8*
  %op = bitcast [32 x i8]* %o to i8*
  %dst = addrspacecast i8* %dp to i8 addrspace(1)*
  %obj = addrspacecast i8* %op to i8 addrspace(1)*
  %field = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 12
  call void @llvm.cj.gcread.generic(i8 addrspace(1)* %dst, i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i32 4)
  ret void
}

; CHECK-LABEL: define void @write_field_off9(
; CHECK: %[[S:.*]] = getelementptr i8, i8 addrspace(1)* %src, i32 8
; CHECK: call void @llvm.memcpy.p1i8.p1i8.i32(i8 addrspace(1)* align 1 %field, i8 addrspace(1)* align 8 %[[S]], i32 2, i1 false)
; CHECK-NOT: llvm.cj.gcwrite.generic
define void @write_field_off9() gc "cangjie" {
  %o = alloca [32 x i8], align 8
  %s = alloca [24 x i8], align 8
  %op = bitcast [32 x i8]* %o to i8*
  %sp = bitcast [24 x i8]* %s to i8*
  %obj = addrspacecast i8* %op to i8 addrspace(1)*
  %src = addrspacecast i8* %sp to i8 addrspace(1)*
  %field = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 9
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 2)
  ret void
}

; A variable element offset proves nothing about the element alignment.
; CHECK-LABEL: define void @read_element_var(
; CHECK: %[[D:.*]] = getelementptr i8, i8 addrspace(1)* %dst, i32 8
; CHECK: call void @llvm.memcpy.p1i8.p1i8.i32(i8 addrspace(1)* align 8 %[[D]], i8 addrspace(1)* align 1 %elem, i32 %size, i1 false)
define void @read_element_var(i64 %idx, i32 %size) gc "cangjie" {
  %d = alloca [24 x i8], align 8
  %o = alloca [64 x i8], align 8
  %dp = bitcast [24 x i8]* %d to i8*
  %op = bitcast [64 x i8]* %o to i8*
  %dst = addrspacecast i8* %dp to i8 addrspace(1)*
  %obj = addrspacecast i8* %op to i8 addrspace(1)*
  %data = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  %elem = getelementptr inbounds i8, i8 addrspace(1)* %data, i64 %idx
  call void @llvm.cj.gcread.generic(i8 addrspace(1)* %dst, i8 addrspace(1)* %obj, i8 addrspace(1)* %elem, i32 %size)
  ret void
}

; Negative cases: a field at an 8-byte multiple of the object start keeps the
; full 8-byte alignment, on both the read and the write side.
; CHECK-LABEL: define void @read_field_off16(
; CHECK: %[[D:.*]] = getelementptr i8, i8 addrspace(1)* %dst, i32 8
; CHECK: call void @llvm.memcpy.p1i8.p1i8.i32(i8 addrspace(1)* align 8 %[[D]], i8 addrspace(1)* align 8 %field, i32 8, i1 false)
define void @read_field_off16() gc "cangjie" {
  %d = alloca [24 x i8], align 8
  %o = alloca [32 x i8], align 8
  %dp = bitcast [24 x i8]* %d to i8*
  %op = bitcast [32 x i8]* %o to i8*
  %dst = addrspacecast i8* %dp to i8 addrspace(1)*
  %obj = addrspacecast i8* %op to i8 addrspace(1)*
  %field = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 16
  call void @llvm.cj.gcread.generic(i8 addrspace(1)* %dst, i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i32 8)
  ret void
}

; CHECK-LABEL: define void @write_field_off8(
; CHECK: %[[S:.*]] = getelementptr i8, i8 addrspace(1)* %src, i32 8
; CHECK: call void @llvm.memcpy.p1i8.p1i8.i32(i8 addrspace(1)* align 8 %field, i8 addrspace(1)* align 8 %[[S]], i32 8, i1 false)
define void @write_field_off8() gc "cangjie" {
  %o = alloca [32 x i8], align 8
  %s = alloca [24 x i8], align 8
  %op = bitcast [32 x i8]* %o to i8*
  %sp = bitcast [24 x i8]* %s to i8*
  %obj = addrspacecast i8* %op to i8 addrspace(1)*
  %src = addrspacecast i8* %sp to i8 addrspace(1)*
  %field = getelementptr inbounds i8, i8 addrspace(1)* %obj, i64 8
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %obj, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
  ret void
}

declare void @llvm.cj.gcread.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*, i32)
declare void @llvm.cj.gcwrite.generic(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*, i32)
