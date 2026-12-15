; REQUIRES: x86-registered-target
; RUN: opt -passes=mergefunc -S %s | FileCheck %s --check-prefix=PRELINK
; RUN: opt -cangjie-pipeline -passes='lto-pre-link<O2>' %s -o %t.full.bc
; RUN: opt -cangjie-pipeline -passes='thinlto-pre-link<O1>' -thinlto-bc %s -o %t.thin.bc
; RUN: llvm-dis %t.full.bc -o - | FileCheck %s --check-prefix=PRELINK
; RUN: llvm-dis %t.thin.bc -o - | FileCheck %s --check-prefix=PRELINK
; RUN: llvm-lto2 run -O2 -cangjie-pipeline -cangjie-full-lto -cj-lto-opt -lto-opaque-pointers=0 -save-temps %t.full.bc -o %t.full \
; RUN:   -r %t.full.bc,raise,px -r '%t.full.bc,rt$CreateError_msg,' -r %t.full.bc,CJ_MCC_ThrowException, \
; RUN:   -r %t.full.bc,CJ_MCC_C2NStub, -r %t.full.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r %t.full.bc,CJ_MCC_N2CStub, -r %t.full.bc,CJ_MCC_OnFinalizerCreated,
; RUN: llvm-dis %t.full.0.4.opt.bc -o - | FileCheck %s --check-prefix=POSTLINK --implicit-check-not=exception_outlined_func
; RUN: llvm-lto2 run -O1 -cangjie-pipeline -cj-lto-opt -lto-opaque-pointers=0 -save-temps %t.thin.bc -o %t.thin \
; RUN:   -r %t.thin.bc,raise,px -r '%t.thin.bc,rt$CreateError_msg,' -r %t.thin.bc,CJ_MCC_ThrowException, \
; RUN:   -r %t.thin.bc,CJ_MCC_C2NStub, -r %t.thin.bc,CJ_MCC_C2NStubNoFP, \
; RUN:   -r %t.thin.bc,CJ_MCC_N2CStub, -r %t.thin.bc,CJ_MCC_OnFinalizerCreated,
; RUN: llvm-dis %t.thin.1.4.opt.bc -o - | FileCheck %s --check-prefix=POSTLINK

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

declare i8 addrspace(1)* @"rt$CreateError_msg"(i32) "cj.exception.factory"
declare void @CJ_MCC_ThrowException(i8 addrspace(1)*)

; PRELINK-LABEL: define void @raise(
; PRELINK: call i8 addrspace(1)* @"rt$CreateError_msg"
; PRELINK-NEXT: {{.*}}call void @CJ_MCC_ThrowException
; PRELINK-NOT: __cj$exception_tail_helper
; POSTLINK-LABEL: define void @raise(
; POSTLINK: call token {{.*}}@"__cj$exception_tail_helper_factory"
; POSTLINK-LABEL: define internal void @"__cj$exception_tail_helper_factory"(
; POSTLINK: call token {{.*}}@CJ_MCC_ThrowException
define void @raise(i1 %failed, i32 %code) gc "cangjie" {
  br i1 %failed, label %throw, label %exit
throw:
  %obj = call i8 addrspace(1)* @"rt$CreateError_msg"(i32 %code)
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %obj)
  unreachable
exit:
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"CJBC", i32 1}
