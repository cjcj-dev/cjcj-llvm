; RUN: opt -passes='cj-exception-tail-outline,cj-exception-tail-outline' -verify-each -S < %s | FileCheck %s

; Exception tail outlining must dispatch strictly on "cj.exception.factory" and
; "cj.exception.tail" function attributes, never on rt$Create*_msg or
; __cj$exception_tail_helper symbol names.

declare void @CJ_MCC_ThrowException(i8 addrspace(1)*)
declare i8 addrspace(1)* @make_error(i32) "cj.exception.factory"
declare i8 addrspace(1)* @"rt$CreateLegacyException_msg"(i32)

; Arbitrarily named factory WITH "cj.exception.factory" IS outlined.
; CHECK-LABEL: define void @caller_attr_factory(
; CHECK: call void @"__cj$exception_tail_helper_factory"(i32 %code, i8 addrspace(1)* (i32)* @make_error)
; CHECK-NEXT: unreachable
define void @caller_attr_factory(i32 %code) gc "cangjie" {
  %obj = call i8 addrspace(1)* @make_error(i32 %code)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; Legacy rt$Create*_msg name WITHOUT "cj.exception.factory" must NOT be outlined.
; CHECK-LABEL: define void @caller_legacy_name_no_attr(
; CHECK: %obj = call i8 addrspace(1)* @"rt$CreateLegacyException_msg"(i32 %code)
; CHECK-NEXT: call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
; CHECK-NEXT: unreachable
define void @caller_legacy_name_no_attr(i32 %code) gc "cangjie" {
  %obj = call i8 addrspace(1)* @"rt$CreateLegacyException_msg"(i32 %code)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; Function marked "cj.exception.tail" (even with an arbitrary name) must NOT be
; outlined again.
; CHECK-LABEL: define internal void @custom_tail_helper(
; CHECK: %obj = call i8 addrspace(1)* @make_error(i32 %code)
; CHECK-NEXT: call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
; CHECK-NEXT: unreachable
define internal void @custom_tail_helper(i32 %code) "cj.exception.tail" gc "cangjie" {
  %obj = call i8 addrspace(1)* @make_error(i32 %code)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
}

; CHECK: define internal void @"__cj$exception_tail_helper_factory"(i32 %0, i8 addrspace(1)* (i32)* %factory) #[[HELPER:[0-9]+]] gc "cangjie"
; CHECK: attributes #[[HELPER]] = { cold minsize noinline noreturn optsize "cj.exception.tail" }
