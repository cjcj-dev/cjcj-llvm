; REQUIRES: x86-registered-target
; RUN: opt -passes='cj-runtime-lowering,cj-exception-tail-outline,cj-ir-verifier' -verify-each -S %s | FileCheck %s --check-prefix=OUTLINE
; RUN: llvm-extract --func=raise %s -o - | opt -cangjie-pipeline -passes='default<O0>' -verify-each -o %t.bc
; RUN: llvm-dis %t.bc -o - | FileCheck %s --check-prefix=STATEPOINT
; RUN: llc -cangjie-pipeline -filetype=obj %t.bc -o %t.obj
; RUN: llvm-readobj --unwind %t.obj | FileCheck %s --check-prefix=UNWIND

target triple = "x86_64-pc-windows-gnu"

declare i32 @"__cj_personality_v0$"(...)
declare i8 addrspace(1)* @"rt$CreateError_msg"(i32) "cj.exception.factory"
declare void @llvm.cj.throw.exception(i8 addrspace(1)*)

; The helper gets a managed frame with Windows unwind information. Both the
; helper call and the direct runtime throw retain a Windows statepoint.
; OUTLINE-LABEL: define void @raise(
; OUTLINE: call void @"__cj$exception_tail_helper_factory"
; OUTLINE-NEXT: unreachable
; STATEPOINT-LABEL: define void @raise(
; STATEPOINT: call token {{.*}}@"__cj$exception_tail_helper_factory"
; STATEPOINT-LABEL: define internal void @"__cj$exception_tail_helper_factory"(
; STATEPOINT: call token {{.*}}@CJ_MCC_ThrowException
; UNWIND: StartAddress: __cj$exception_tail_helper_factory

define void @raise(i32 %code) gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
  %obj = call i8 addrspace(1)* @"rt$CreateError_msg"(i32 %code)
  call void @llvm.cj.throw.exception(i8 addrspace(1)* %obj)
  unreachable
}

; A locally handled throw retains its invoke and unwind edge.
; OUTLINE-LABEL: define void @catch_here(
; OUTLINE: invoke void @CJ_MCC_ThrowException
; OUTLINE-NEXT: to label %dead unwind label %handler
define void @catch_here(i32 %code) gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
  %obj = call i8 addrspace(1)* @"rt$CreateError_msg"(i32 %code)
  invoke void @llvm.cj.throw.exception(i8 addrspace(1)* %obj)
      to label %dead unwind label %handler
dead:
  unreachable
handler:
  %lp = landingpad token cleanup
  resume token %lp
}

; OUTLINE-LABEL: define internal void @"__cj$exception_tail_helper_factory"(
; OUTLINE-SAME: #[[HELPER:[0-9]+]] gc "cangjie" personality i32 (...)* @"__cj_personality_v0$"
; OUTLINE: call void @CJ_MCC_ThrowException
; OUTLINE: attributes #[[HELPER]] = { {{.*}}uwtable
