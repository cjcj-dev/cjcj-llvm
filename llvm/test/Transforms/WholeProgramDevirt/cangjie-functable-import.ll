; RUN: opt -S -passes=wholeprogramdevirt -wholeprogramdevirt-summary-action=import -wholeprogramdevirt-read-summary=%S/Inputs/import-single-impl.yaml < %s | FileCheck %s --check-prefixes=CHECK,SINGLE
; RUN: opt -S -passes=wholeprogramdevirt -wholeprogramdevirt-summary-action=import -wholeprogramdevirt-read-summary=%S/Inputs/import-uniform-ret-val.yaml < %s | FileCheck %s --check-prefixes=CHECK,UNIFORM
; RUN: opt -S -passes=wholeprogramdevirt -wholeprogramdevirt-summary-action=import -wholeprogramdevirt-read-summary=%S/Inputs/import-vcp.yaml < %s | FileCheck %s --check-prefixes=CHECK,NOADDR
; RUN: opt -S -passes=wholeprogramdevirt -wholeprogramdevirt-summary-action=import -wholeprogramdevirt-read-summary=%S/Inputs/import-branch-funnel.yaml < %s | FileCheck %s --check-prefixes=CHECK,NOADDR

; ThinLTO import in a module that defines a CJFuncTable global must still
; apply SingleImpl and UniformRetVal resolutions, while refusing address-based
; VirtualConstProp and BranchFunnel resolutions on CJFuncTable slots.

target datalayout = "e-p:64:64"
target triple = "x86_64-unknown-linux-gnu"

@local_cj.ft = private constant [1 x ptr] [ptr @local_impl], !type !0 #0

define i32 @local_impl(ptr %this, i32 %x) {
  ret i32 %x
}

; CHECK-LABEL: define i32 @call_imported(
define i32 @call_imported(ptr %obj, ptr %ft) #1 {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"typeid1")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %wrapped = call ptr @llvm.cj.vfe.info(ptr %fptr, metadata !"typeid1", i64 0)
  ; SINGLE:      %r = call i32 @singleimpl1(ptr %obj, i32 1)
  ; SINGLE-NEXT: ret i32 %r
  ; UNIFORM-NOT: call i32 %
  ; UNIFORM:     ret i32 42
  ; NOADDR-NOT:  branch_funnel
  ; NOADDR-NOT:  getelementptr i8, ptr %ft, i32 42
  ; NOADDR:      %r = call i32 %wrapped(ptr %obj, i32 1)
  ; NOADDR-NEXT: ret i32 %r
  %r = call i32 %wrapped(ptr %obj, i32 1)
  ret i32 %r
}

declare i1 @llvm.type.test(ptr, metadata)
declare void @llvm.assume(i1)
declare ptr @llvm.cj.vfe.info(ptr, metadata, i64)

attributes #0 = { "CJFuncTable" }
attributes #1 = { "target-features"="+retpoline" }

!0 = !{i64 0, !"typeid1"}
