; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-untrusted-nonnull-heap=false -print-after=cj-barrier-lowering -verify-machineinstrs -o /dev/null %s 2>&1 | FileCheck %s --check-prefix=DISABLED

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@singleton = global ptr addrspace(1) null, align 8

; Positive 1: !untrusted_ref static ref read followed by dominating non-null check
; proves heap origin for inbounds field access.
; CHECK-LABEL: define ptr addrspace(1) @pos_static_untrusted_after_null_check(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
; DISABLED-LABEL: define ptr addrspace(1) @pos_static_untrusted_after_null_check(
; DISABLED: @g_cjHeapRangeStart
; DISABLED: ret ptr addrspace(1)
define ptr addrspace(1) @pos_static_untrusted_after_null_check() gc "cangjie" {
entry:
  %p = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %is_null = icmp eq ptr addrspace(1) %p, null
  br i1 %is_null, label %none, label %some

some:
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 2
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v

none:
  ret ptr addrspace(1) null
}

; Positive 2: Lazy-singleton PHI of two edge-null-checked !untrusted_ref static reads,
; chained into an !untrusted_ref Option<Class> field read, null check, and gc.relocate.
; CHECK-LABEL: define ptr addrspace(1) @pos_singleton_phi_and_chained_option_field(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @pos_singleton_phi_and_chained_option_field(i1 %cond) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %c1 = icmp eq ptr addrspace(1) %r1, null
  br i1 %c1, label %init, label %merge

init:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %c2 = icmp eq ptr addrspace(1) %r2, null
  br i1 %c2, label %none, label %merge

merge:
  %ts = phi ptr addrspace(1) [ %r1, %entry ], [ %r2, %init ]
  %fslot = getelementptr inbounds ptr, ptr addrspace(1) %ts, i64 10
  %opt = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %ts, ptr addrspace(1) %fslot), !untrusted_ref !0
  %c3 = icmp eq ptr addrspace(1) %opt, null
  br i1 %c3, label %none, label %some

some:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void ()) @safepoint, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %opt) ]
  %opt.reloc = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  %subslot = getelementptr inbounds ptr, ptr addrspace(1) %opt.reloc, i64 2
  %res = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %opt.reloc, ptr addrspace(1) %subslot)
  ret ptr addrspace(1) %res

none:
  ret ptr addrspace(1) null
}

; Positive 3: Post-PHI null check on Option<Class> PHI [heap_alloc, a], [null, b].
; CHECK-LABEL: define ptr addrspace(1) @pos_post_phi_null_check_heap_or_null(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @pos_post_phi_null_check_heap_or_null(ptr %ti, i1 %cond) gc "cangjie" {
entry:
  br i1 %cond, label %alloc_bb, label %merge

alloc_bb:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24)
  %obj = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  br label %merge

merge:
  %p = phi ptr addrspace(1) [ %obj, %alloc_bb ], [ null, %entry ]
  %ok = icmp ne ptr addrspace(1) %p, null
  br i1 %ok, label %use, label %done

use:
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v

done:
  ret ptr addrspace(1) null
}

; Positive 4: Loop-carried !untrusted_ref linked-list traversal with null checks on entry and backedge.
; CHECK-LABEL: define ptr addrspace(1) @pos_untrusted_linked_list_loop(
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK-NOT: @__cj_heap_range_scan_slow
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @pos_untrusted_linked_list_loop() gc "cangjie" {
entry:
  %head = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %c0 = icmp eq ptr addrspace(1) %head, null
  br i1 %c0, label %done, label %loop

loop:
  %cur = phi ptr addrspace(1) [ %head, %entry ], [ %next, %loop ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %cur, i64 1
  %next = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %cur, ptr addrspace(1) %slot), !untrusted_ref !0
  %c1 = icmp eq ptr addrspace(1) %next, null
  br i1 %c1, label %exit, label %loop

exit:
  ret ptr addrspace(1) %cur

done:
  ret ptr addrspace(1) null
}

; Positive 5: Runtime domain propagation through !untrusted_ref field read on unknown %this
; AFTER dominating null check. Only %this probes @g_cjHeapRangeStart; follower reuses %cj.inheap.known.
; CHECK-LABEL: define ptr addrspace(1) @pos_runtime_domain_untrusted_after_null_check(
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: %cj.inheap.known = phi i1
; CHECK: br i1 %cj.inheap.known, label %loadFast
; CHECK-NOT: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @pos_runtime_domain_untrusted_after_null_check(ptr addrspace(1) %this) gc "cangjie" {
entry:
  %s1 = getelementptr inbounds ptr, ptr addrspace(1) %this, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this, ptr addrspace(1) %s1), !untrusted_ref !0
  %c = icmp eq ptr addrspace(1) %a, null
  br i1 %c, label %none, label %some

some:
  %s2 = getelementptr inbounds ptr, ptr addrspace(1) %a, i64 1
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %s2)
  ret ptr addrspace(1) %b

none:
  ret ptr addrspace(1) null
}

; Negative 1: !untrusted_ref WITHOUT a dominating null check MUST keep @g_cjHeapRangeStart.
; CHECK-LABEL: define ptr addrspace(1) @neg_untrusted_without_null_check(
; CHECK: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_untrusted_without_null_check() gc "cangjie" {
entry:
  %p = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v
}

; Negative 2: @local object (CJ_MCC_NewLocalObject) even WITH null check MUST keep @g_cjHeapRangeStart.
; CHECK-LABEL: define ptr addrspace(1) @neg_local_object_with_null_check(
; CHECK: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_local_object_with_null_check(ptr %ti) gc "cangjie" {
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewLocalObject, i32 2, i32 0, ptr %ti, i32 24)
  %loc = call ptr addrspace(1) @llvm.cj.gc.result.p1(token %tok)
  %c = icmp ne ptr addrspace(1) %loc, null
  br i1 %c, label %some, label %none

some:
  %s1 = getelementptr inbounds ptr, ptr addrspace(1) %loc, i64 1
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %loc, ptr addrspace(1) %s1), !untrusted_ref !0
  %c2 = icmp ne ptr addrspace(1) %a, null
  br i1 %c2, label %use, label %none

use:
  %s2 = getelementptr inbounds ptr, ptr addrspace(1) %a, i64 1
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %s2)
  ret ptr addrspace(1) %b

none:
  ret ptr addrspace(1) null
}

; Negative 3: Stack alloca slot even WITH null check MUST NOT drop check on loaded child.
; CHECK-LABEL: define ptr addrspace(1) @neg_stack_alloca_untrusted_with_null_check(
; CHECK: @g_cjHeapRangeStart
; CHECK: @g_cjHeapRangeStart
; CHECK-NOT: cj.inheap.known
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_stack_alloca_untrusted_with_null_check() gc "cangjie" {
entry:
  %slot0 = alloca ptr addrspace(1), align 8
  %slot1 = addrspacecast ptr %slot0 to ptr addrspace(1)
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) null, ptr addrspace(1) %slot1), !untrusted_ref !0
  %c = icmp ne ptr addrspace(1) %a, null
  br i1 %c, label %some, label %none

some:
  %s2 = getelementptr inbounds ptr, ptr addrspace(1) %a, i64 1
  %b = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %a, ptr addrspace(1) %s2)
  ret ptr addrspace(1) %b

none:
  ret ptr addrspace(1) null
}

; Negative 4: FFI / inttoptr pointer even WITH null check MUST keep @g_cjHeapRangeStart.
; CHECK-LABEL: define ptr addrspace(1) @neg_inttoptr_with_null_check(
; CHECK: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_inttoptr_with_null_check(i64 %raw) gc "cangjie" {
entry:
  %p = inttoptr i64 %raw to ptr addrspace(1)
  %c = icmp ne ptr addrspace(1) %p, null
  br i1 %c, label %some, label %none

some:
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v

none:
  ret ptr addrspace(1) null
}

; Negative 5: Mixed PHI where only ONE incoming arm is null-checked MUST keep @g_cjHeapRangeStart.
; CHECK-LABEL: define ptr addrspace(1) @neg_mixed_checked_and_unchecked_phi(
; CHECK: @g_cjHeapRangeStart
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_mixed_checked_and_unchecked_phi(i1 %cond) gc "cangjie" {
entry:
  br i1 %cond, label %left, label %right

left:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  %c1 = icmp eq ptr addrspace(1) %r1, null
  br i1 %c1, label %none, label %merge

right:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @singleton), !untrusted_ref !0
  br label %merge

merge:
  %p = phi ptr addrspace(1) [ %r1, %left ], [ %r2, %right ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %p, i64 1
  %v = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %p, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %v

none:
  ret ptr addrspace(1) null
}

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewLocalObject(ptr, i32)
declare void @safepoint()
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.result.p1(token)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32 immarg, i32 immarg)
declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

!0 = !{}
