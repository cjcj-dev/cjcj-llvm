; RUN: opt --opaque-pointers -passes='cj-exception-tail-outline,cj-ir-verifier' -verify-each -S < %s | FileCheck %s
;
; Opaque-pointer constructors carrying "cj-agg-type" on aggregate parameters
; (such as record.std.core:String) still use the ordinary C ABI. Outlined
; helpers must accept them, forward "cj-agg-type" onto both the helper
; parameter and the indirect call, keep distinct aggregate layouts separate,
; and refuse conflicting callsite vs callee annotations.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, i8*, i8*, i8* }
%"record.std.core:String" = type { ptr addrspace(1), i32, i32 }
%"record.custom:Other" = type { i64, i64 }

@exc_a = external global %TypeInfo
@exc_b = external global %TypeInfo

declare noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare ptr addrspace(1) @ctor_str_a(ptr addrspace(1), ptr "cj-agg-type"="record.std.core:String", ptr)
declare ptr addrspace(1) @ctor_str_b(ptr addrspace(1), ptr "cj-agg-type"="record.std.core:String", ptr)
declare ptr addrspace(1) @ctor_str_args(ptr addrspace(1), ptr "cj-agg-type"="record.std.core:String")
declare ptr addrspace(1) @ctor_other_args(ptr addrspace(1), ptr "cj-agg-type"="record.custom:Other")
declare ptr addrspace(1) @"rt$CreateStrError_msg"(ptr "cj-agg-type"="record.std.core:String") "cj.exception.factory"
declare ptr addrspace(1) @"rt$CreateOtherError_msg"(ptr "cj-agg-type"="record.custom:Other") "cj.exception.factory"

; CHECK-LABEL: define void @canonical_str_a(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr @exc_a, i32 40, ptr @ctor_str_a, ptr @exc_a, ptr "cj-agg-type"="record.std.core:String" %msg)
; CHECK-NEXT: unreachable
define void @canonical_str_a(ptr "cj-agg-type"="record.std.core:String" %msg) gc "cangjie" {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_str_a(ptr addrspace(1) %obj, ptr "cj-agg-type"="record.std.core:String" %msg, ptr @exc_a)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Shares the exact same helper as @canonical_str_a.
; CHECK-LABEL: define void @canonical_str_b(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr @exc_b, i32 48, ptr @ctor_str_b, ptr @exc_b, ptr "cj-agg-type"="record.std.core:String" %msg)
; CHECK-NEXT: unreachable
define void @canonical_str_b(ptr "cj-agg-type"="record.std.core:String" %msg) gc "cangjie" {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_b, i32 48)
  %init = call ptr addrspace(1) @ctor_str_b(ptr addrspace(1) %obj, ptr %msg, ptr @exc_b)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Two-arg (ref, String*) constructor outlines with forwarded "cj-agg-type",
; including when the operand itself carries no layout attribute (e.g. an opaque
; pointer argument where only the callee declares "cj-agg-type").
; CHECK-LABEL: define void @args1_str(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args1_ref_alloc_noalias"(ptr @exc_a, i32 40, ptr @ctor_str_args, ptr "cj-agg-type"="record.std.core:String" %msg)
; CHECK-NEXT: unreachable
define void @args1_str(ptr %msg) gc "cangjie" {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_str_args(ptr addrspace(1) %obj, ptr %msg)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Conflicting callsite vs callee "cj-agg-type" must stay inline.
; CHECK-LABEL: define void @conflicting_agg_type(
; CHECK: call ptr addrspace(1) @ctor_other_args(
; CHECK-NEXT: call void @CJ_MCC_ThrowException(
define void @conflicting_agg_type(ptr "cj-agg-type"="record.std.core:String" %msg) gc "cangjie" {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_other_args(ptr addrspace(1) %obj, ptr "cj-agg-type"="record.std.core:String" %msg)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Factory call carrying "cj-agg-type" outlines and forwards the attribute.
; CHECK-LABEL: define void @factory_str(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_factory"(ptr "cj-agg-type"="record.std.core:String" %msg, ptr @"rt$CreateStrError_msg")
; CHECK-NEXT: unreachable
define void @factory_str(ptr "cj-agg-type"="record.std.core:String" %msg) gc "cangjie" {
  %obj = call ptr addrspace(1) @"rt$CreateStrError_msg"(ptr %msg)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; Distinct aggregate layout ("record.custom:Other") with the same opaque ptr
; FunctionType must materialize a separate factory helper instead of reusing
; the String helper.
; CHECK-LABEL: define void @factory_other(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_factory.1"(ptr "cj-agg-type"="record.custom:Other" %other, ptr @"rt$CreateOtherError_msg")
; CHECK-NEXT: unreachable
define void @factory_other(ptr "cj-agg-type"="record.custom:Other" %other) gc "cangjie" {
  %obj = call ptr addrspace(1) @"rt$CreateOtherError_msg"(ptr "cj-agg-type"="record.custom:Other" %other)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; CHECK: define internal void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr %alloc_ti, i32 %alloc_size, ptr %ctor, ptr %ctor_ti, ptr "cj-agg-type"="record.std.core:String" %msg)
; CHECK: call ptr addrspace(1) %ctor(ptr addrspace(1) %obj, ptr "cj-agg-type"="record.std.core:String" %msg, ptr %ctor_ti)

; CHECK: define internal void @"__cj$exception_tail_helper_args1_ref_alloc_noalias"(ptr %alloc_ti, i32 %alloc_size, ptr %ctor, ptr "cj-agg-type"="record.std.core:String" %0)
; CHECK: call ptr addrspace(1) %ctor(ptr addrspace(1) %obj, ptr "cj-agg-type"="record.std.core:String" %0)

; CHECK: define internal void @"__cj$exception_tail_helper_factory"(ptr "cj-agg-type"="record.std.core:String" %0, ptr %factory)
; CHECK: call ptr addrspace(1) %factory(ptr "cj-agg-type"="record.std.core:String" %0)

; CHECK: define internal void @"__cj$exception_tail_helper_factory.1"(ptr "cj-agg-type"="record.custom:Other" %0, ptr %factory)
; CHECK: call ptr addrspace(1) %factory(ptr "cj-agg-type"="record.custom:Other" %0)
