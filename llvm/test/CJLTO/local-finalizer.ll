; REQUIRES: x86-registered-target
; RUN: llvm-as %s -o %t.full.bc
; RUN: llvm-lto2 run -cangjie-pipeline -cangjie-full-lto -lto-opaque-pointers=0 -debug-pass-manager -save-temps %t.full.bc -o %t.full \
; RUN:   -r %t.full.bc,run,px -r %t.full.bc,new_local, -r %t.full.bc,use, \
; RUN:   -r %t.full.bc,CJ_MCC_AddLocalFinalizer, 2>&1 | FileCheck %s --check-prefix=PASSES
; RUN: llvm-dis %t.full.0.4.opt.bc -o - | FileCheck %s
; RUN: opt -module-summary %s -o %t.thin.bc
; RUN: llvm-lto2 run -cangjie-pipeline -lto-opaque-pointers=0 -debug-pass-manager -save-temps %t.thin.bc -o %t.thin \
; RUN:   -r %t.thin.bc,run,px -r %t.thin.bc,new_local, -r %t.thin.bc,use, \
; RUN:   -r %t.thin.bc,CJ_MCC_AddLocalFinalizer, 2>&1 | FileCheck %s --check-prefix=PASSES
; RUN: llvm-dis %t.thin.1.4.opt.bc -o - | FileCheck %s

; PASSES: Running pass: CJGCInstrReplace on run
; PASSES: Running pass: CJGCInstrRestore on run
; PASSES: Running pass: ManagedABIGateVerifierPass on [module]
; PASSES: Running pass: CJInsertRemoveLocalFinalizer on run
; PASSES: Running pass: CJRewriteStatepoint on [module]

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

declare i8 addrspace(1)* @new_local()
declare void @CJ_MCC_AddLocalFinalizer(i8 addrspace(1)*)
declare void @use(i8 addrspace(1)*)

define void @run() gc "cangjie" {
; CHECK-LABEL: define void @run(
; CHECK: call token {{.*}}@CJ_MCC_AddLocalFinalizer
; CHECK: call token {{.*}}@use
; CHECK: call token {{.*}}@CJ_MCC_RemoveLocalFinalizer
; CHECK-NOT: call token {{.*}}@CJ_MCC_RemoveLocalFinalizer
; CHECK: ret void
  %obj = call i8 addrspace(1)* @new_local()
  call void @CJ_MCC_AddLocalFinalizer(i8 addrspace(1)* %obj)
  call void @use(i8 addrspace(1)* %obj)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"CJBC", i32 1}
