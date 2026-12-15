; RUN: opt -passes=cj-runtime-lowering,verify -S %s | FileCheck %s
; RUN: opt -passes='cj-runtime-lowering,always-inline,function(instcombine,simplifycfg),verify' -S %s | FileCheck %s --check-prefix=BOUND
; RUN: opt -passes=cj-runtime-lowering,cj-rewrite-statepoint,verify -S %s -o %t.ll
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu %t.ll -o - | FileCheck %s --check-prefix=X86
; REQUIRES: x86-registered-target
target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8**, i8*, i8* }
%layout.half = type { i64, [0 x i16] }
@half.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 2, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !0
%layout.word = type { i64, [0 x i32] }
@word.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 4, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !1
%layout.wide = type { i64, [0 x i64] }
@wide.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 8, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !2
%layout.refs = type { i64, [0 x i8 addrspace(1)*] }
@refs.ti = constant %TypeInfo { i8* null, i8 -126, i8 0, i16 0, i32 8, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }, !RelatedType !3

; CHECK-LABEL: @half(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: [[FITS:%.*]] = icmp ult i64 [[LEN]], 8192
; CHECK-NEXT: br i1 [[FITS]], label %array.fast, label %array.slow
; CHECK: [[PAY:%.*]] = shl nuw i64 [[LEN]], 1
; CHECK-NEXT: [[PAD:%.*]] = add i64 [[PAY]], 23
; CHECK-NEXT: [[SIZE:%.*]] = and i64 [[PAD]], -8
; CHECK: @CJ_MCC_NewArray16({{.*}}i64 [[LEN]], i64 [[SIZE]]){{.*}}!fast_new_array
; CHECK: array.slow:
; CHECK: @CJ_MCC_NewArray16({{.*}}i64 [[LEN]], i64 poison)
; X86-LABEL: half:
; X86: .LNewArrayFastPath
; X86: leaq (%rax,%rdx), %r8
; X86-NEXT: cmpq %r10, %r8
; X86-NEXT: jg [[SLOW:.LNewArraySlowPath[0-9]+]]
; X86: movq %rsi, 8(%rax)
; X86: [[SLOW]]:
; X86: callq CJ_MCC_NewArray16
define i8 addrspace(1)* @half(i64 %n) alwaysinline gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @half.ti to i8*), i64 %n, i64 2)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: @word(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: [[FITS:%.*]] = icmp ult i64 [[LEN]], 4096
; CHECK-NEXT: br i1 [[FITS]], label %array.fast, label %array.slow
; CHECK: [[PAY:%.*]] = shl nuw i64 [[LEN]], 2
; CHECK-NEXT: [[PAD:%.*]] = add i64 [[PAY]], 23
; CHECK-NEXT: [[SIZE:%.*]] = and i64 [[PAD]], -8
; CHECK: @CJ_MCC_NewArray32({{.*}}i64 [[LEN]], i64 [[SIZE]]){{.*}}!fast_new_array
; CHECK: array.slow:
; CHECK: @CJ_MCC_NewArray32({{.*}}i64 [[LEN]], i64 poison)
; X86-LABEL: word:
; X86: .LNewArrayFastPath
; X86: leaq (%rax,%rdx), %r8
; X86-NEXT: cmpq %r10, %r8
; X86-NEXT: jg [[SLOW:.LNewArraySlowPath[0-9]+]]
; X86: movq %rsi, 8(%rax)
; X86: [[SLOW]]:
; X86: callq CJ_MCC_NewArray32
define i8 addrspace(1)* @word(i64 %n) alwaysinline gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @word.ti to i8*), i64 %n, i64 4)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: @wide(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: [[FITS:%.*]] = icmp ult i64 [[LEN]], 2048
; CHECK-NEXT: br i1 [[FITS]], label %array.fast, label %array.slow
; CHECK: [[PAY:%.*]] = shl nuw i64 [[LEN]], 3
; CHECK-NEXT: [[PAD:%.*]] = add i64 [[PAY]], 23
; CHECK-NEXT: [[SIZE:%.*]] = and i64 [[PAD]], -8
; CHECK: @CJ_MCC_NewArray64({{.*}}i64 [[LEN]], i64 [[SIZE]]){{.*}}!fast_new_array
; CHECK: array.slow:
; CHECK: @CJ_MCC_NewArray64({{.*}}i64 [[LEN]], i64 poison)
; X86-LABEL: wide:
; X86: .LNewArrayFastPath
; X86: leaq (%rax,%rdx), %r8
; X86-NEXT: cmpq %r10, %r8
; X86-NEXT: jg [[SLOW:.LNewArraySlowPath[0-9]+]]
; X86: movq %rsi, 8(%rax)
; X86: [[SLOW]]:
; X86: callq CJ_MCC_NewArray64
define i8 addrspace(1)* @wide(i64 %n) alwaysinline gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @wide.ti to i8*), i64 %n, i64 8)
  ret i8 addrspace(1)* %p
}

; CHECK-LABEL: @refs(
; CHECK: [[LEN:%.*]] = freeze i64 %n
; CHECK-NEXT: [[FITS:%.*]] = icmp ult i64 [[LEN]], 2048
; CHECK-NEXT: br i1 [[FITS]], label %array.fast, label %array.slow
; CHECK: [[PAY:%.*]] = shl nuw i64 [[LEN]], 3
; CHECK-NEXT: [[PAD:%.*]] = add i64 [[PAY]], 23
; CHECK-NEXT: [[SIZE:%.*]] = and i64 [[PAD]], -8
; CHECK: @CJ_MCC_NewObjArray({{.*}}i64 [[LEN]], i64 [[SIZE]]){{.*}}!fast_new_array
; CHECK: array.slow:
; CHECK: @CJ_MCC_NewObjArray({{.*}}i64 [[LEN]], i64 poison)
; X86-LABEL: refs:
; X86: .LNewArrayFastPath
; X86: leaq (%rax,%rdx), %r8
; X86-NEXT: cmpq %r10, %r8
; X86-NEXT: jg [[SLOW:.LNewArraySlowPath[0-9]+]]
; X86: movq %rsi, 8(%rax)
; X86: [[SLOW]]:
; X86: callq CJ_MCC_NewObjArray
define i8 addrspace(1)* @refs(i64 %n) alwaysinline gc "cangjie" {
  %p = call i8 addrspace(1)* @llvm.cj.malloc.array(i8* bitcast (%TypeInfo* @refs.ti to i8*), i64 %n, i64 8)
  ret i8 addrspace(1)* %p
}

; BOUND-LABEL: @zero(
; BOUND-NOT: br i1
; BOUND: @CJ_MCC_NewObjArray({{.*}}i64 0, i64 16)
; BOUND-NEXT: ret
define i8 addrspace(1)* @zero() gc "cangjie" {
  %p = call i8 addrspace(1)* @refs(i64 0)
  ret i8 addrspace(1)* %p
}

; BOUND-LABEL: @last(
; BOUND-NOT: br i1
; BOUND: @CJ_MCC_NewObjArray({{.*}}i64 2047, i64 16392)
; BOUND-NEXT: ret
define i8 addrspace(1)* @last() gc "cangjie" {
  %p = call i8 addrspace(1)* @refs(i64 2047)
  ret i8 addrspace(1)* %p
}

; BOUND-LABEL: @limit(
; BOUND-NOT: br i1
; BOUND: @CJ_MCC_NewObjArray({{.*}}i64 2048, i64 poison)
; BOUND-NEXT: ret
define i8 addrspace(1)* @limit() gc "cangjie" {
  %p = call i8 addrspace(1)* @refs(i64 2048)
  ret i8 addrspace(1)* %p
}

; BOUND-LABEL: @negative(
; BOUND-NOT: br i1
; BOUND: @CJ_MCC_NewObjArray({{.*}}i64 -1, i64 poison)
; BOUND-NEXT: ret
define i8 addrspace(1)* @negative() gc "cangjie" {
  %p = call i8 addrspace(1)* @refs(i64 -1)
  ret i8 addrspace(1)* %p
}

; BOUND-LABEL: @wrap(
; BOUND-NOT: br i1
; BOUND: @CJ_MCC_NewObjArray({{.*}}i64 2305843009213693952, i64 poison)
; BOUND-NEXT: ret
define i8 addrspace(1)* @wrap() gc "cangjie" {
  %p = call i8 addrspace(1)* @refs(i64 2305843009213693952)
  ret i8 addrspace(1)* %p
}

declare i8 addrspace(1)* @llvm.cj.malloc.array(i8*, i64, i64)
!0 = !{%layout.half undef}
!1 = !{%layout.word undef}
!2 = !{%layout.wide undef}
!3 = !{%layout.refs undef}
