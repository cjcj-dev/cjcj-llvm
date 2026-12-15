; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt -passes=cj-runtime-lowering,verify -S < %s | FileCheck %s
; RUN: opt -passes=cj-runtime-lowering,cj-rewrite-statepoint,verify -S < %s -o %t.ll
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs < %t.ll | FileCheck %s --check-prefix=X86
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs < %t.ll | FileCheck %s --check-prefix=A64
;
; MaxArrayFast = 16 KiB (< 64 KiB LARGE_ARRAY_INIT_SEGMENT_SIZE):
; Array<Record>(512) (4,112 B) and Array<Record>(2047) (16,392 B) take TLAB
; fast path; Array<Record>(2048) and Array<Record>(2049) fall back to slow path.

target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8**, i8*, i8* }
%layout.refs = type { i64, [0 x i8 addrspace(1)*] }
@refs.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 8, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !0
%layout.bytes = type { i64, [0 x i8] }
@bytes.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 1, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !1

; CHECK-LABEL: define i8 addrspace(1)* @refs_512(
; CHECK-NOT: icmp
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObjArray({{.*}}i64 512, i64 4112){{.*}}!fast_new_array
; CHECK-NEXT: ret
; X86-LABEL: refs_512:
; X86: .LNewArrayFastPath
; X86: callq CJ_MCC_NewObjArray
; A64-LABEL: refs_512:
; A64: .LNewArrayFastPath
; A64: bl CJ_MCC_NewObjArray
define i8 addrspace(1)* @refs_512() gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 512, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: define i8 addrspace(1)* @refs_2047(
; CHECK-NOT: icmp
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObjArray({{.*}}i64 2047, i64 16392){{.*}}!fast_new_array
; CHECK-NEXT: ret
define i8 addrspace(1)* @refs_2047() gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 2047, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: define i8 addrspace(1)* @refs_2048(
; CHECK-NOT: icmp
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObjArray({{.*}}i64 2048, i64 poison)
; CHECK-NOT: !fast_new_array
; CHECK-NEXT: ret
define i8 addrspace(1)* @refs_2048() gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 2048, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: define i8 addrspace(1)* @refs_2049(
; CHECK-NOT: icmp
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObjArray({{.*}}i64 2049, i64 poison)
; CHECK-NOT: !fast_new_array
; CHECK-NEXT: ret
; X86-LABEL: refs_2049:
; X86-NOT: .LNewArrayFastPath
; X86: callq CJ_MCC_NewObjArray
; A64-LABEL: refs_2049:
; A64-NOT: .LNewArrayFastPath
; A64: bl CJ_MCC_NewObjArray
define i8 addrspace(1)* @refs_2049() gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 2049, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: define i8 addrspace(1)* @refs_dynamic(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: icmp ult i64 [[LEN]], 2048
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewObjArray({{.*}}i64 [[LEN]], i64 {{%.*}}){{.*}}!fast_new_array
define i8 addrspace(1)* @refs_dynamic(i64 %n) gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 %n, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: define i8 addrspace(1)* @bytes_dynamic(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: icmp ult i64 [[LEN]], 16384
; CHECK: call noalias i8 addrspace(1)* @CJ_MCC_NewArray8({{.*}}i64 [[LEN]], i64 {{%.*}}){{.*}}!fast_new_array
define i8 addrspace(1)* @bytes_dynamic(i64 %n) gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @bytes.ti to i8*), i64 %n, i64 1)
  ret i8 addrspace(1)* %p
}

declare i8 addrspace(1)* @llvm.cj.malloc.array(i8*, i64, i64)
!0 = !{%layout.refs undef}
!1 = !{%layout.bytes undef}
