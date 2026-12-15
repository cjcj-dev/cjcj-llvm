; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-barrier-domain-reuse=false -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=NOREUSE

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%"ObjLayout.TestClass" = type { ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1) }
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr }

@root = global ptr addrspace(1) null
@"TestClass.ti" = external global %TypeInfo, !RelatedType !1

; Positive 1: CJ_MCC_NewArrayGeneric is always a managed heap allocation.
; CHECK-LABEL: define ptr addrspace(1) @known_heap_new_array_generic(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @known_heap_new_array_generic(ptr %ti, i64 %len) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64)) @CJ_MCC_NewArrayGeneric, i32 2, i32 0, ptr %ti, i64 %len)
  %arr = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %arr, i64 2
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %arr, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v
}

; Positive 2: CJ_MCC_NewWeakRefObject is always a managed heap allocation.
; CHECK-LABEL: define ptr addrspace(1) @known_heap_new_weakref_obj(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @known_heap_new_weakref_obj(ptr %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewWeakRefObject, i32 2, i32 0, ptr %ti, i32 24)
  %obj = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %obj, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v
}

; Positive 3: Cycle-safe GFP proves loop-carried relocated heap PHI.
; CHECK-LABEL: define ptr addrspace(1) @known_heap_phi_cycle_reloc(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @known_heap_phi_cycle_reloc(ptr %ti, i1 %cond) gc "cangjie" {
entry:
  %tok0 = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24)
  %alloc = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok0)
  br label %loop
loop:
  %cur = phi ptr addrspace(1) [ %alloc, %entry ], [ %reloc, %loop ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %cur, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %cur, ptr addrspace(1) %slot)
  %tok1 = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, ptr elementtype(void ()) @safepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %cur) ]
  %reloc = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok1, i32 0, i32 0)
  br i1 %cond, label %loop, label %exit
exit:
  ret ptr addrspace(1) %v
}

; Positive 4: Cycle-safe GFP proves linked-list traversal rooted at gcread.static.ref.
; CHECK-LABEL: define ptr addrspace(1) @known_heap_phi_cycle_static_chain(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @known_heap_phi_cycle_static_chain(i1 %cond) gc "cangjie" {
entry:
  %init = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @root)
  br label %loop
loop:
  %cur = phi ptr addrspace(1) [ %init, %entry ], [ %next, %loop ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %cur, i64 1
  %next = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %cur, ptr addrspace(1) %slot)
  br i1 %cond, label %loop, label %exit
exit:
  ret ptr addrspace(1) %next
}

; Positive 5: Runtime InHeap propagation across a chain of gcread.ref -> gcread.ref -> gcwrite.ref.
; Only the root parameter access probes @g_cjHeapRangeStart; followers reuse %cj.inheap.known
; and retain their runtime accessor fallbacks.
; CHECK-LABEL: define void @runtime_domain_chain_propagation(
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: %cj.inheap.known = phi i1
; CHECK: br i1 %cj.inheap.known, label %loadFast
; CHECK: @CJ_MCC_ReadRefField
; CHECK: br i1 %cj.inheap.known, label %storeFast
; CHECK: @CJ_MCC_WriteRefField_Strong
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: ret void
; NOREUSE-LABEL: define void @runtime_domain_chain_propagation(
; NOREUSE: @g_cjHeapRangeStart
; NOREUSE: @g_cjHeapRangeStart
; NOREUSE: @g_cjHeapRangeStart
; NOREUSE: ret void
define void @runtime_domain_chain_propagation(ptr addrspace(1) %this, ptr addrspace(1) %val) gc "cangjie" {
entry:
  %s1 = getelementptr inbounds ptr, ptr addrspace(1) %this, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this, ptr addrspace(1) %s1)
  %s2 = getelementptr inbounds ptr, ptr addrspace(1) %a, i64 1
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %s2)
  %s3 = getelementptr inbounds ptr, ptr addrspace(1) %b, i64 1
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %val, ptr addrspace(1) %b, ptr addrspace(1) %s3, i32 1)
  ret void
}

; Positive 6: Dominating TypeInfo equality guard proves non-inbounds constant and
; constant-select field GEPs lie inside the object (40 bytes: 8 header + 32 payload),
; sharing a single @g_cjHeapRangeStart probe on %obj.
; CHECK-LABEL: define ptr addrspace(1) @typeinfo_guarded_fields_and_select(
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: %cj.inheap.known = phi i1
; CHECK: br i1 %cj.inheap.known, label %loadFast
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @typeinfo_guarded_fields_and_select(ptr addrspace(1) %obj, i1 %sel) gc "cangjie" {
entry:
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %eq = icmp eq ptr %ti, @"TestClass.ti"
  br i1 %eq, label %hit, label %miss
hit:
  %f1 = getelementptr ptr, ptr addrspace(1) %obj, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f1)
  %idx = select i1 %sel, i64 2, i64 4
  %f2 = getelementptr ptr, ptr addrspace(1) %obj, i64 %idx
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f2)
  %c = icmp eq ptr addrspace(1) %a, null
  %r = select i1 %c, ptr addrspace(1) %b, ptr addrspace(1) %a
  ret ptr addrspace(1) %r
miss:
  ret ptr addrspace(1) null
}

; Negative 1: CJ_MCC_NewLocalObject is a local/non-heap allocation and MUST keep range checks.
; CHECK-LABEL: define ptr addrspace(1) @neg_local_object_alloc(
; CHECK: @g_cjHeapRangeStart
; CHECK: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_local_object_alloc(ptr %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewLocalObject, i32 2, i32 0, ptr %ti, i32 24)
  %loc = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %loc, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %loc, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v
}

; Negative 2: Mixed PHI of heap allocation and function argument MUST keep range checks.
; CHECK-LABEL: define ptr addrspace(1) @neg_mixed_phi_heap_and_param(
; CHECK: @g_cjHeapRangeStart
; CHECK: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_mixed_phi_heap_and_param(ptr %ti, ptr addrspace(1) %arg, i1 %cond) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24)
  %alloc = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  br i1 %cond, label %left, label %merge
left:
  br label %merge
merge:
  %p = phi ptr addrspace(1) [ %alloc, %left ], [ %arg, %entry ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v
}

; Negative 3: !untrusted_ref stops runtime domain propagation; both reads MUST probe.
; CHECK-LABEL: define ptr addrspace(1) @neg_untrusted_ref_stops_chain(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: cj.inheap.known
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_untrusted_ref_stops_chain(ptr addrspace(1) %this) gc "cangjie" {
entry:
  %s1 = getelementptr inbounds ptr, ptr addrspace(1) %this, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this, ptr addrspace(1) %s1), !untrusted_ref !0
  %s2 = getelementptr inbounds ptr, ptr addrspace(1) %a, i64 1
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %s2)
  ret ptr addrspace(1) %b
}

; Negative 4: TypeInfo-guarded object offset >= total size (offset 40 == size 40) MUST keep its own probe.
; CHECK-LABEL: define ptr addrspace(1) @neg_typeinfo_out_of_bounds(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: cj.inheap.known
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_typeinfo_out_of_bounds(ptr addrspace(1) %obj) gc "cangjie" {
entry:
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %eq = icmp eq ptr %ti, @"TestClass.ti"
  br i1 %eq, label %hit, label %miss
hit:
  %f1 = getelementptr ptr, ptr addrspace(1) %obj, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %f1)
  %oob = getelementptr ptr, ptr addrspace(1) %obj, i64 5
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %oob)
  %c = icmp eq ptr addrspace(1) %a, null
  %r = select i1 %c, ptr addrspace(1) %b, ptr addrspace(1) %a
  ret ptr addrspace(1) %r
miss:
  ret ptr addrspace(1) null
}

; Negative 5: A stack alloca slot MUST NOT propagate its non-heap decision onto a loaded child ref.
; CHECK-LABEL: define ptr addrspace(1) @neg_stack_alloca_stops_chain(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: cj.inheap.known
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_stack_alloca_stops_chain() gc "cangjie" {
entry:
  %slot0 = alloca ptr addrspace(1), align 8
  %slot1 = addrspacecast ptr %slot0 to ptr addrspace(1)
  %r = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) null, ptr addrspace(1) %slot1)
  %field = getelementptr inbounds ptr, ptr addrspace(1) %r, i64 1
  %child = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %r, ptr addrspace(1) %field)
  ret ptr addrspace(1) %child
}

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewLocalObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewArrayGeneric(ptr, i64)
declare ptr addrspace(1) @CJ_MCC_NewWeakRefObject(ptr, i32)
declare void @safepoint()
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.result.p1(token)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

!0 = !{}
!1 = !{%ObjLayout.TestClass undef}
