; RUN: opt -S -passes=wholeprogramdevirt -whole-program-visibility < %s | FileCheck %s
; RUN: opt -module-summary -S < %s | FileCheck %s --check-prefix=SUMMARY

; Cangjie .ft function tables may be copied at runtime by CJ_MCC_UpdateVMT,
; so address-based WPD resolutions (UniqueRetVal, VirtualConstProp
; before/after-table bytes, and ICallBranchFunnel) must be skipped for slots
; backed by CJFuncTable globals. Value-based resolutions (SingleImpl and
; UniformRetVal) depend only on slot contents and remain enabled, including
; through @llvm.cj.vfe.info. Non-CJFuncTable vtables in the same module keep
; full WPD.

target datalayout = "e-p:64:64"
target triple = "x86_64-unknown-linux-gnu"

; Single-implementation CJFuncTable (direct load + @llvm.cj.vfe.info wrapper).
@cj_single1.ft = private constant [1 x ptr] [ptr @cj_only_impl], !type !0 #0
@cj_single2.ft = private constant [1 x ptr] [ptr @cj_only_impl], !type !0 #0

; Multi-implementation CJFuncTable with uniform return value (42).
@cj_uniform1.ft = private constant [1 x ptr] [ptr @ret42_a], !type !1 #0
@cj_uniform2.ft = private constant [1 x ptr] [ptr @ret42_b], !type !1 #0

; Multi-implementation CJFuncTable with unique bool return value (would be
; UniqueRetVal address comparison for ordinary vtables).
@cj_unique1.ft = private constant [1 x ptr] [ptr @ret_true], !type !2 #0
@cj_unique2.ft = private constant [1 x ptr] [ptr @ret_false], !type !2 #0

; Multi-implementation CJFuncTable with distinct int return values (would be
; VirtualConstProp before/after bytes + rebuildGlobal for ordinary vtables).
; CHECK: @cj_vcp1.ft = private constant [1 x ptr] [ptr @ret10], !type {{![0-9]+}}{{.*}}#0
; CHECK: @cj_vcp2.ft = private constant [1 x ptr] [ptr @ret20], !type {{![0-9]+}}{{.*}}#0
@cj_vcp1.ft = private constant [1 x ptr] [ptr @ret10], !type !3 #0
@cj_vcp2.ft = private constant [1 x ptr] [ptr @ret20], !type !3 #0

; Multi-implementation CJFuncTable under +retpoline (would be ICallBranchFunnel
; for ordinary vtables).
@cj_funnel1.ft = private constant [1 x ptr] [ptr @vf_a], !type !4 #0
@cj_funnel2.ft = private constant [1 x ptr] [ptr @vf_b], !type !4 #0

; Ordinary non-CJFuncTable vtables in the SAME module still get full WPD
; (UniqueRetVal / VirtualConstProp).
@plain_vcp1 = constant [1 x ptr] [ptr @ret10], !type !5
@plain_vcp2 = constant [1 x ptr] [ptr @ret20], !type !5

define void @cj_only_impl(ptr %this) {
  ret void
}

define i32 @ret42_a(ptr %this) {
  ret i32 42
}

define i32 @ret42_b(ptr %this) {
  ret i32 42
}

define i1 @ret_true(ptr %this) {
  ret i1 true
}

define i1 @ret_false(ptr %this) {
  ret i1 false
}

define i32 @ret10(ptr %this) {
  ret i32 10
}

define i32 @ret20(ptr %this) {
  ret i32 20
}

define void @vf_a(ptr %this) {
  ret void
}

define void @vf_b(ptr %this) {
  ret void
}

; CHECK-LABEL: define void @call_cj_single_direct(
; CHECK-NOT:     call void %
; CHECK:         call void @cj_only_impl(ptr %obj)
define void @call_cj_single_direct(ptr %obj, ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Single")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  call void %fptr(ptr %obj)
  ret void
}

; CHECK-LABEL: define void @call_cj_single_vfe(
; CHECK-NOT:     call void %
; CHECK:         call void @cj_only_impl(ptr %obj)
; SUMMARY-DAG:   gv: (name: "call_cj_single_vfe", {{.*}}vFuncId: (guid: {{[0-9]+}}, offset: 0)
define void @call_cj_single_vfe(ptr %obj, ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Single")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %wrapped = call ptr @llvm.cj.vfe.info(ptr %fptr, metadata !"Single", i64 0)
  call void %wrapped(ptr %obj)
  ret void
}

; @llvm.cj.vfe.info itself is not a virtual call; when its result is not called,
; neither WPD nor ModuleSummaryAnalysis may treat the intrinsic as a call site.
; CHECK-LABEL: define ptr @vfe_without_call(
; CHECK:         %wrapped = call ptr @llvm.cj.vfe.info(ptr %fptr, metadata !"Single", i64 0)
; CHECK-NEXT:    ret ptr %wrapped
; SUMMARY-DAG:   gv: (name: "vfe_without_call", summaries: (function: (module: ^0, flags: ({{[^)]*}}), insts: 5)))
define ptr @vfe_without_call(ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Single")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %wrapped = call ptr @llvm.cj.vfe.info(ptr %fptr, metadata !"Single", i64 0)
  ret ptr %wrapped
}

; CHECK-LABEL: define i32 @call_cj_uniform(
; CHECK-NOT:     call i32 %
; CHECK:         ret i32 42
define i32 @call_cj_uniform(ptr %obj, ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Uniform")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %r = call i32 %fptr(ptr %obj)
  ret i32 %r
}

; CHECK-LABEL: define i1 @call_cj_unique_stays_indirect(
; CHECK-NOT:     icmp eq ptr %ft
; CHECK:         %r = call i1 %fptr(ptr %obj)
; CHECK-NEXT:    ret i1 %r
define i1 @call_cj_unique_stays_indirect(ptr %obj, ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Unique")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %r = call i1 %fptr(ptr %obj)
  ret i1 %r
}

; CHECK-LABEL: define i32 @call_cj_vcp_stays_indirect(
; CHECK-NOT:     getelementptr i8, ptr %ft
; CHECK:         %r = call i32 %fptr(ptr %obj)
; CHECK-NEXT:    ret i32 %r
define i32 @call_cj_vcp_stays_indirect(ptr %obj, ptr %ft) {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.VCP")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  %r = call i32 %fptr(ptr %obj)
  ret i32 %r
}

; CHECK-LABEL: define void @call_cj_funnel_stays_indirect(
; CHECK-NOT:     branch_funnel
; CHECK:         call void %fptr(ptr %obj)
define void @call_cj_funnel_stays_indirect(ptr %obj, ptr %ft) #1 {
  %p = call i1 @llvm.type.test(ptr %ft, metadata !"_CJT.vt.Funnel")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %ft
  call void %fptr(ptr %obj)
  ret void
}

; CHECK-LABEL: define i32 @call_plain_vcp_optimized(
; CHECK-NOT:     call i32 %
; CHECK:         getelementptr i8, ptr %vt, i32
; CHECK:         load i32, ptr
define i32 @call_plain_vcp_optimized(ptr %obj, ptr %vt) {
  %p = call i1 @llvm.type.test(ptr %vt, metadata !"plain_vcp")
  call void @llvm.assume(i1 %p)
  %fptr = load ptr, ptr %vt
  %r = call i32 %fptr(ptr %obj)
  ret i32 %r
}

declare i1 @llvm.type.test(ptr, metadata)
declare void @llvm.assume(i1)
declare ptr @llvm.cj.vfe.info(ptr, metadata, i64)

attributes #0 = { "CJFuncTable" }
attributes #1 = { "target-features"="+retpoline" }

!0 = !{i64 0, !"_CJT.vt.Single"}
!1 = !{i64 0, !"_CJT.vt.Uniform"}
!2 = !{i64 0, !"_CJT.vt.Unique"}
!3 = !{i64 0, !"_CJT.vt.VCP"}
!4 = !{i64 0, !"_CJT.vt.Funnel"}
!5 = !{i64 0, !"plain_vcp"}
