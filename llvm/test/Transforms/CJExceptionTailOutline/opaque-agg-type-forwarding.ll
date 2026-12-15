; RUN: opt --opaque-pointers -passes='cj-exception-tail-outline,cj-ir-verifier' -verify-each -S < %s | FileCheck %s
;
; Opaque-pointer constructors carrying !cj.param.layouts on aggregate parameters
; (such as record.std.core:String) still use the ordinary C ABI. Outlined
; helpers must accept them, forward !cj.param.layouts onto both the helper
; function and the indirect call, keep distinct aggregate layouts separate,
; and refuse conflicting callsite vs callee annotations.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, i8*, i8*, i8* }
%"record.std.core:String" = type { ptr addrspace(1), i32, i32 }
%"record.custom:Other" = type { i64, i64 }

@exc_a = external global %TypeInfo
@exc_b = external global %TypeInfo

declare noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MCC_ThrowException(ptr addrspace(1))
declare !cj.param.layouts !0 ptr addrspace(1) @ctor_str_a(ptr addrspace(1), ptr, ptr)
declare !cj.param.layouts !0 ptr addrspace(1) @ctor_str_b(ptr addrspace(1), ptr, ptr)
declare !cj.param.layouts !0 ptr addrspace(1) @ctor_str_args(ptr addrspace(1), ptr)
declare !cj.param.layouts !1 ptr addrspace(1) @ctor_other_args(ptr addrspace(1), ptr)
declare !cj.param.layouts !2 ptr addrspace(1) @"rt$CreateStrError_msg"(ptr) "cj.exception.factory"
declare !cj.param.layouts !3 ptr addrspace(1) @"rt$CreateOtherError_msg"(ptr) "cj.exception.factory"

; CHECK-LABEL: define void @canonical_str_a(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr @exc_a, i32 40, ptr @ctor_str_a, ptr @exc_a, ptr %msg){{.*}}, !cj.param.layouts ![[CALL_STR:[0-9]+]]
; CHECK-NEXT: unreachable
define void @canonical_str_a(ptr %msg) gc "cangjie" !cj.param.layouts !2 {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_str_a(ptr addrspace(1) %obj, ptr %msg, ptr @exc_a), !cj.param.layouts !0
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Shares the exact same helper as @canonical_str_a.
; CHECK-LABEL: define void @canonical_str_b(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr @exc_b, i32 48, ptr @ctor_str_b, ptr @exc_b, ptr %msg){{.*}}, !cj.param.layouts ![[CALL_STR]]
; CHECK-NEXT: unreachable
define void @canonical_str_b(ptr %msg) gc "cangjie" !cj.param.layouts !2 {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_b, i32 48)
  %init = call ptr addrspace(1) @ctor_str_b(ptr addrspace(1) %obj, ptr %msg, ptr @exc_b)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Two-arg (ref, String*) constructor outlines with forwarded !cj.param.layouts,
; including when the operand itself carries no layout metadata (only callee does).
; CHECK-LABEL: define void @args1_str(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_args1_ref_alloc_noalias"(ptr @exc_a, i32 40, ptr @ctor_str_args, ptr %msg){{.*}}, !cj.param.layouts ![[ARGS1_STR:[0-9]+]]
; CHECK-NEXT: unreachable
define void @args1_str(ptr %msg) gc "cangjie" {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_str_args(ptr addrspace(1) %obj, ptr %msg)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Conflicting callsite vs callee !cj.param.layouts must stay inline.
; CHECK-LABEL: define void @conflicting_agg_type(
; CHECK: call ptr addrspace(1) @ctor_other_args(
; CHECK-NEXT: call void @CJ_MCC_ThrowException(
define void @conflicting_agg_type(ptr %msg) gc "cangjie" !cj.param.layouts !2 {
  %obj = call noalias ptr addrspace(1) @CJ_MCC_NewObject(ptr @exc_a, i32 40)
  %init = call ptr addrspace(1) @ctor_other_args(ptr addrspace(1) %obj, ptr %msg), !cj.param.layouts !0
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %init)
  unreachable
}

; Factory call carrying !cj.param.layouts outlines and forwards the metadata.
; CHECK-LABEL: define void @factory_str(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_factory"(ptr %msg, ptr @"rt$CreateStrError_msg"){{.*}}, !cj.param.layouts ![[FAC_STR:[0-9]+]]
; CHECK-NEXT: unreachable
define void @factory_str(ptr %msg) gc "cangjie" !cj.param.layouts !2 {
  %obj = call ptr addrspace(1) @"rt$CreateStrError_msg"(ptr %msg)
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; Distinct aggregate layout ("record.custom:Other") with the same opaque ptr
; FunctionType must materialize a separate factory helper instead of reusing
; the String helper.
; CHECK-LABEL: define void @factory_other(
; CHECK-NEXT: call void @"__cj$exception_tail_helper_factory.1"(ptr %other, ptr @"rt$CreateOtherError_msg"){{.*}}, !cj.param.layouts ![[FAC_OTHER:[0-9]+]]
; CHECK-NEXT: unreachable
define void @factory_other(ptr %other) gc "cangjie" !cj.param.layouts !3 {
  %obj = call ptr addrspace(1) @"rt$CreateOtherError_msg"(ptr %other), !cj.param.layouts !3
  call void @CJ_MCC_ThrowException(ptr addrspace(1) %obj)
  unreachable
}

; CHECK: define internal void @"__cj$exception_tail_helper_string_ref_alloc_noalias"(ptr %alloc_ti, i32 %alloc_size, ptr %ctor, ptr %ctor_ti, ptr %msg) {{.*}}!cj.param.layouts ![[CALL_STR]]
; CHECK: call ptr addrspace(1) %ctor(ptr addrspace(1) %obj, ptr %msg, ptr %ctor_ti), !cj.param.layouts ![[CTOR_STR:[0-9]+]]

; CHECK: define internal void @"__cj$exception_tail_helper_args1_ref_alloc_noalias"(ptr %alloc_ti, i32 %alloc_size, ptr %ctor, ptr %0) {{.*}}!cj.param.layouts ![[ARGS1_STR]]
; CHECK: call ptr addrspace(1) %ctor(ptr addrspace(1) %obj, ptr %0), !cj.param.layouts ![[CTOR_STR]]

; CHECK: define internal void @"__cj$exception_tail_helper_factory"(ptr %0, ptr %factory) {{.*}}!cj.param.layouts ![[FAC_STR]]
; CHECK: call ptr addrspace(1) %factory(ptr %0), !cj.param.layouts ![[FAC_STR]]

; CHECK: define internal void @"__cj$exception_tail_helper_factory.1"(ptr %0, ptr %factory) {{.*}}!cj.param.layouts ![[FAC_OTHER]]
; CHECK: call ptr addrspace(1) %factory(ptr %0), !cj.param.layouts ![[FAC_OTHER]]

; CHECK-DAG: ![[CTOR_STR]] = !{i32 1, %"record.std.core:String" undef}
; CHECK-DAG: ![[CALL_STR]] = !{i32 4, %"record.std.core:String" undef}
; CHECK-DAG: ![[ARGS1_STR]] = !{i32 3, %"record.std.core:String" undef}
; CHECK-DAG: ![[FAC_STR]] = !{i32 0, %"record.std.core:String" undef}
; CHECK-DAG: ![[FAC_OTHER]] = !{i32 0, %"record.custom:Other" undef}

!0 = !{i32 1, %"record.std.core:String" undef}
!1 = !{i32 1, %"record.custom:Other" undef}
!2 = !{i32 0, %"record.std.core:String" undef}
!3 = !{i32 0, %"record.custom:Other" undef}
