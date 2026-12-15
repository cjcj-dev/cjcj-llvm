; RUN: opt --cangjie-pipeline -passes=place-safepoints -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=place-safepoints -spp-counted-loop-trip-width=16 -verify-each -S %s | FileCheck %s --check-prefix=TW16
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=GC

; 1. Multi-PHI (6 header PHIs) nested non-FP loop MUST strip-mine (HardMaxNestedPhis = 8).
; CHECK-LABEL: @nested_multi_phi_non_fp(
; CHECK: strip.chunk:
; CHECK: inner:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
;
; GC-LABEL: @nested_multi_phi_non_fp(
; GC: strip.chunk:
; GC: inner:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
; GC: @llvm.cj.gc.statepoint
define i64 @nested_multi_phi_non_fp(ptr %p, i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %o0 = phi i64 [ 0, %entry ], [ %a0.n, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %a0 = phi i64 [ %o0, %outer ], [ %a0.n, %inner ]
  %a1 = phi i64 [ 1, %outer ], [ %a1.n, %inner ]
  %a2 = phi i64 [ 2, %outer ], [ %a2.n, %inner ]
  %a3 = phi i64 [ 3, %outer ], [ %a3.n, %inner ]
  %a4 = phi i64 [ 4, %outer ], [ %a4.n, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %a0.n = add i64 %a0, %v
  %a1.n = xor i64 %a1, %v
  %a2.n = add i64 %a2, %a1.n
  %a3.n = sub i64 %a3, %a2.n
  %a4.n = or i64 %a4, %a3.n
  %j.next = add i64 %j, 1
  %inner.cond = icmp slt i64 %j.next, %m
  br i1 %inner.cond, label %inner, label %outer.latch

outer.latch:
  %sum = add i64 %a0.n, %a4.n
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret i64 %sum
}

; 2. Conditional-preheader nested FP 3-block loop (fasta generateDna bb10 shape:
;    SimplifyCFG folded preheader into guard branch, 3 blocks, <= 32 insts,
;    1 integer PHI + FP compare): MUST strip-mine via strip.pre + strip.chunk.
; CHECK-LABEL: @nested_cond_preheader_fp_scan(
; CHECK: strip.pre:
; CHECK: strip.chunk:
; CHECK: inner.header:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: inner.latch:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @nested_cond_preheader_fp_scan(ptr %probs, i64 %n, i64 %k, double %r) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %outer.latch ]
  %has_k = icmp sgt i64 %k, 0
  br i1 %has_k, label %inner.header, label %outer.latch

inner.header:
  %y = phi i64 [ 0, %outer ], [ %y.next, %inner.latch ]
  %p = getelementptr double, ptr %probs, i64 %y
  %pv = load double, ptr %p, align 8
  %hit = fcmp fast olt double %r, %pv
  br i1 %hit, label %inner.hit, label %inner.latch

inner.hit:
  br label %outer.latch

inner.latch:
  %y.next = add nuw nsw i64 %y, 1
  %done = icmp eq i64 %y.next, %k
  br i1 %done, label %outer.latch, label %inner.header

outer.latch:
  %found = phi i64 [ 0, %outer ], [ %y, %inner.hit ], [ %k, %inner.latch ]
  %acc.next = add i64 %acc, %found
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret i64 %acc.next
}

; 3. Header-counted early-exit loop (pdqSortLoopAsc partitionRightBranchlessAsc
;    shape: while (first < last && a[first] < pivot) first++): MUST strip-mine
;    with strip.done in header and safepoint only on strip.poll.backedge.
; CHECK-LABEL: @header_counted_early_exit_asc(
; CHECK: strip.chunk:
; CHECK: %strip.start = phi i64 [ %strip.init, %entry ], [ %first, %strip.poll.backedge ]
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.start
; CHECK: %strip.stop = add i64 %strip.start, %strip.step
; CHECK: loop.header:
; CHECK: %strip.done = icmp eq i64 %first, %strip.stop
; CHECK: br i1 %strip.done, label %strip.poll, label %loop.body
; CHECK: loop.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: br i1 %lt_pivot, label %loop.header, label %exit
; CHECK: strip.poll:
; CHECK: %in_bounds = icmp slt i64 %first, %strip.limit
; CHECK: br i1 %in_bounds, label %strip.poll.backedge, label %exit
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT: br label %strip.chunk
;
; GC-LABEL: @header_counted_early_exit_asc(
; GC: strip.chunk:
; GC: loop.body:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
; GC: @llvm.cj.gc.statepoint
define i64 @header_counted_early_exit_asc(ptr addrspace(1) %arr, i64 %start, i64 %last, i64 %pivot) gc "cangjie" {
entry:
  br label %loop.header

loop.header:
  %first = phi i64 [ %start, %entry ], [ %next, %loop.body ]
  %in_bounds = icmp slt i64 %first, %last
  br i1 %in_bounds, label %loop.body, label %exit

loop.body:
  %gep = getelementptr inbounds i64, ptr addrspace(1) %arr, i64 %first
  %val = load i64, ptr addrspace(1) %gep, align 8
  %next = add i64 %first, 1
  %lt_pivot = icmp slt i64 %val, %pivot
  br i1 %lt_pivot, label %loop.header, label %exit

exit:
  %res = phi i64 [ %first, %loop.header ], [ %first, %loop.body ]
  ret i64 %res
}

; 4. Header-counted descending early-exit loop (partition right scan:
;    while (first < last && !(a[last-1] < pivot)) last--).
; CHECK-LABEL: @header_counted_early_exit_desc(
; CHECK: strip.chunk:
; CHECK: %strip.dist = sub i64 %strip.start, %strip.limit
; CHECK: %strip.stop = sub i64 %strip.start, %strip.step
; CHECK: loop.header:
; CHECK: %strip.done = icmp eq i64 %last, %strip.stop
; CHECK: br i1 %strip.done, label %strip.poll, label %loop.body
; CHECK: loop.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @header_counted_early_exit_desc(ptr addrspace(1) %arr, i64 %first, i64 %end, i64 %pivot) gc "cangjie" {
entry:
  br label %loop.header

loop.header:
  %last = phi i64 [ %end, %entry ], [ %prev, %loop.body ]
  %in_bounds = icmp slt i64 %first, %last
  br i1 %in_bounds, label %loop.body, label %exit

loop.body:
  %prev = add i64 %last, -1
  %gep = getelementptr inbounds i64, ptr addrspace(1) %arr, i64 %prev
  %val = load i64, ptr addrspace(1) %gep, align 8
  %ge_pivot = icmp sge i64 %val, %pivot
  br i1 %ge_pivot, label %loop.header, label %exit

exit:
  %res = phi i64 [ %last, %loop.header ], [ %last, %loop.body ]
  ret i64 %res
}

; 5. POSITIVE: Bounded-inner-loop safepoint elision in 3-level fasta generateDna
;    nest: outer dynamic count > 0 -> middle modular smin(count, 60) loop
;    (<= 60 iters, NO nsw/nuw) -> inner strip-mined y < keys_len loop.
;    Inner is strip-mined, middle poll is ELIDED (no poll & no strip.chunk for
;    middle), and outer loop KEEPS its safepoint poll (60 * 1024 <= 65536).
; CHECK-LABEL: @bounded_middle_loop_fasta_nest(
; CHECK: outer.header:
; CHECK: middle.header:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.pre:
; CHECK: strip.chunk:
; CHECK: inner.header:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: middle.latch:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @bounded_middle_loop_fasta_nest(ptr %probs, i64 %count_init, i64 %keys_len, double %r) gc "cangjie" {
entry:
  %pos0 = icmp sgt i64 %count_init, 0
  br i1 %pos0, label %outer.header, label %exit

outer.header:
  %count = phi i64 [ %count_init, %entry ], [ %sub_count, %outer.latch ]
  %o.outer = phi i64 [ 0, %entry ], [ %o.next.outer, %outer.latch ]
  %line = call i64 @llvm.smin.i64(i64 %count, i64 60)
  %sub_count = sub nsw i64 %count, %line
  %o.end = add i64 %o.outer, %line
  br label %middle.header

middle.header:
  %o = phi i64 [ %o.outer, %outer.header ], [ %o.next, %middle.latch ]
  %has_k = icmp sgt i64 %keys_len, 0
  br i1 %has_k, label %inner.header, label %middle.latch

inner.header:
  %y = phi i64 [ 0, %middle.header ], [ %y.next, %inner.latch ]
  %p = getelementptr double, ptr %probs, i64 %y
  %pv = load double, ptr %p, align 8
  %hit = fcmp fast olt double %r, %pv
  br i1 %hit, label %middle.latch, label %inner.latch

inner.latch:
  %y.next = add nuw nsw i64 %y, 1
  %y.done = icmp eq i64 %y.next, %keys_len
  br i1 %y.done, label %middle.latch, label %inner.header

middle.latch:
  %o.next = add i64 %o, 1
  %mid.done = icmp eq i64 %o.next, %o.end
  br i1 %mid.done, label %outer.latch, label %middle.header

outer.latch:
  %o.next.outer = add i64 %o.end, 1
  %more = icmp sgt i64 %sub_count, 0
  br i1 %more, label %outer.header, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %o.next.outer, %outer.latch ]
  ret i64 %res
}

; 6. NEGATIVE: Middle loop with cap 65 (> 64) enclosing strip-mined inner loop
;    MUST NOT elide its safepoint poll.
; CHECK-LABEL: @reject_middle_loop_over_64(
; CHECK: middle.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @reject_middle_loop_over_64(ptr %probs, i64 %count_init, i64 %keys_len, double %r) gc "cangjie" {
entry:
  %pos0 = icmp sgt i64 %count_init, 0
  br i1 %pos0, label %outer.header, label %exit

outer.header:
  %count = phi i64 [ %count_init, %entry ], [ %sub_count, %outer.latch ]
  %o.outer = phi i64 [ 0, %entry ], [ %o.next.outer, %outer.latch ]
  %line = call i64 @llvm.smin.i64(i64 %count, i64 65)
  %sub_count = sub nsw i64 %count, %line
  %o.end = add i64 %o.outer, %line
  br label %middle.header

middle.header:
  %o = phi i64 [ %o.outer, %outer.header ], [ %o.next, %middle.latch ]
  %has_k = icmp sgt i64 %keys_len, 0
  br i1 %has_k, label %inner.header, label %middle.latch

inner.header:
  %y = phi i64 [ 0, %middle.header ], [ %y.next, %inner.latch ]
  %p = getelementptr double, ptr %probs, i64 %y
  %pv = load double, ptr %p, align 8
  %hit = fcmp fast olt double %r, %pv
  br i1 %hit, label %middle.latch, label %inner.latch

inner.latch:
  %y.next = add nuw nsw i64 %y, 1
  %y.done = icmp eq i64 %y.next, %keys_len
  br i1 %y.done, label %middle.latch, label %inner.header

middle.latch:
  %o.next = add i64 %o, 1
  %mid.done = icmp eq i64 %o.next, %o.end
  br i1 %mid.done, label %outer.latch, label %middle.header

outer.latch:
  %o.next.outer = add i64 %o.end, 1
  %more = icmp sgt i64 %sub_count, 0
  br i1 %more, label %outer.header, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %o.next.outer, %outer.latch ]
  ret i64 %res
}

; 7. NEGATIVE: Bounded inner loop containing a conditional non-leaf call MUST
;    NOT be elided when the call does not dominate the latch (or if it is
;    conditional on a branch, keeps its backedge poll).
; CHECK-LABEL: @reject_bounded_inner_with_cond_call(
; CHECK: middle.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define void @reject_bounded_inner_with_cond_call(i64 %count_init, i1 %flag) gc "cangjie" {
entry:
  %pos0 = icmp sgt i64 %count_init, 0
  br i1 %pos0, label %outer.header, label %exit

outer.header:
  %count = phi i64 [ %count_init, %entry ], [ %sub_count, %outer.latch ]
  %o.outer = phi i64 [ 0, %entry ], [ %o.end, %outer.latch ]
  %line = call i64 @llvm.smin.i64(i64 %count, i64 60)
  %sub_count = sub nsw i64 %count, %line
  %o.end = add i64 %o.outer, %line
  br label %middle.header

middle.header:
  %o = phi i64 [ %o.outer, %outer.header ], [ %o.next, %middle.latch ]
  br i1 %flag, label %do.call, label %middle.latch

do.call:
  call void @external_alloc_or_call()
  br label %middle.latch

middle.latch:
  %o.next = add i64 %o, 1
  %mid.done = icmp eq i64 %o.next, %o.end
  br i1 %mid.done, label %outer.latch, label %middle.header

outer.latch:
  %more = icmp sgt i64 %sub_count, 0
  br i1 %more, label %outer.header, label %exit

exit:
  ret void
}

declare i64 @llvm.smin.i64(i64, i64)
declare void @external_alloc_or_call()

; 8. POSITIVE: Innermost call-free modular loop bounded <= 64 (Init + smin(X, 60)
;    without nsw/nuw) inside an enclosing outer loop -> inner safepoint ELIDED
;    with zero strip.chunk overhead while outer loop KEEPS its poll.
; CHECK-LABEL: @bounded_innermost_elided_outer_keeps_poll(
; CHECK-NOT: strip.chunk
; CHECK: inner:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @bounded_innermost_elided_outer_keeps_poll(ptr %p, i64 %n, i64 %k) gc "cangjie" {
entry:
  %pos = icmp sgt i64 %k, 0
  br i1 %pos, label %outer, label %exit

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %sum = phi i64 [ 0, %entry ], [ %s.next, %outer.latch ]
  %cap = call i64 @llvm.smin.i64(i64 %k, i64 60)
  %end = add i64 %i, %cap
  br label %inner

inner:
  %j = phi i64 [ %i, %outer ], [ %j.next, %inner ]
  %s = phi i64 [ %sum, %outer ], [ %s.next, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %s.next = add i64 %s, %v
  %j.next = add i64 %j, 1
  %done = icmp eq i64 %j.next, %end
  br i1 %done, label %outer.latch, label %inner

outer.latch:
  %i.next = add i64 %i, 1
  %more = icmp slt i64 %i.next, %n
  br i1 %more, label %outer, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %s.next, %outer.latch ]
  ret i64 %res
}

; 9. NEGATIVE: Unbounded inner loop MUST NOT be elided (gets strip-mined with
;    poll on strip.poll.backedge, and outer keeps its poll).
; CHECK-LABEL: @unbounded_inner_not_elided(
; CHECK: strip.chunk:
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @unbounded_inner_not_elided(ptr %p, i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %sum = phi i64 [ 0, %entry ], [ %s.next, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %s = phi i64 [ %sum, %outer ], [ %s.next, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %s.next = add i64 %s, %v
  %j.next = add i64 %j, 1
  %done = icmp eq i64 %j.next, %m
  br i1 %done, label %outer.latch, label %inner

outer.latch:
  %i.next = add i64 %i, 1
  %more = icmp slt i64 %i.next, %n
  br i1 %more, label %outer, label %exit

exit:
  ret i64 %s.next
}

; 10. P0-4 NEGATIVE REGRESSION: triangle CFG where entry branches (%k > 0) to
;     %merge vs %else -> %merge. IDom(%merge) == %entry, but %else bypasses the
;     guard so %k can be <= 0 (smin(%k, 60) <= 0 wraps 2^64 iterations!).
;     Inner loop MUST NOT be elided (must strip-mine or keep poll).
; CHECK-LABEL: @reject_triangle_cfg_false_positive_guard(
; CHECK: strip.chunk:
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @reject_triangle_cfg_false_positive_guard(ptr %p, i64 %n, i64 %k) gc "cangjie" {
entry:
  %pos = icmp sgt i64 %k, 0
  br i1 %pos, label %merge, label %else

else:
  br label %merge

merge:
  br label %outer

outer:
  %i = phi i64 [ 0, %merge ], [ %i.next, %outer.latch ]
  %sum = phi i64 [ 0, %merge ], [ %s.next, %outer.latch ]
  %cap = call i64 @llvm.smin.i64(i64 %k, i64 60)
  %end = add i64 %i, %cap
  br label %inner

inner:
  %j = phi i64 [ %i, %outer ], [ %j.next, %inner ]
  %s = phi i64 [ %sum, %outer ], [ %s.next, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %s.next = add i64 %s, %v
  %j.next = add i64 %j, 1
  %done = icmp eq i64 %j.next, %end
  br i1 %done, label %outer.latch, label %inner

outer.latch:
  %i.next = add i64 %i, 1
  %more = icmp slt i64 %i.next, %n
  br i1 %more, label %outer, label %exit

exit:
  ret i64 %s.next
}

; 11. P1-1 NEGATIVE REGRESSION: freeze(smin(smax(add nsw %x, 1, 1), 60)) without
;     a dominating branch guard. SCEV proves smax(add nsw %x, 1, 1) strictly
;     positive (S: [1, INT_MAX]), yet at %x == INT64_MAX add nsw produces
;     poison -> smax/smin propagate poison -> freeze may materialize 0
;     (2^64-iter wrap). MUST NOT elide!
; CHECK-LABEL: @reject_freeze_nsw_poison_without_branch_guard(
; CHECK: strip.chunk:
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
declare i64 @llvm.smax.i64(i64, i64)

define i64 @reject_freeze_nsw_poison_without_branch_guard(ptr %p, i64 %n, i64 %x) gc "cangjie" {
entry:
  %poison_src = add nsw i64 %x, 1
  %clamped_lo = call i64 @llvm.smax.i64(i64 %poison_src, i64 1)
  %smin_v = call i64 @llvm.smin.i64(i64 %clamped_lo, i64 60)
  %fr = freeze i64 %smin_v
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %sum = phi i64 [ 0, %entry ], [ %s.next, %outer.latch ]
  %end = add i64 %i, %fr
  br label %inner

inner:
  %j = phi i64 [ %i, %outer ], [ %j.next, %inner ]
  %s = phi i64 [ %sum, %outer ], [ %s.next, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %s.next = add i64 %s, %v
  %j.next = add i64 %j, 1
  %done = icmp eq i64 %j.next, %end
  br i1 %done, label %outer.latch, label %inner

outer.latch:
  %i.next = add i64 %i, 1
  %more = icmp slt i64 %i.next, %n
  br i1 %more, label %outer, label %exit

exit:
  ret i64 %s.next
}

; 12. P1-2 NEGATIVE REGRESSION: middle loop (MaxTrips = 40) containing TWO
;     sequential sibling strip-mined subloops (each 1024 unpolled iters).
;     With TripWidth=16 (budget 65536), each subloop alone gives 40*1024 = 40960
;     <= 65536, but their sum gives 40*(1024+1024) = 81920 > 65536!
;     Middle loop MUST KEEP its safepoint poll under TripWidth=16, while under
;     default TripWidth=32 (budget 2^32) 81920 <= 2^32 elides middle.latch's
;     poll (positive control).
; CHECK-LABEL: @reject_sibling_subloops_sum_exceeds_tripwidth(
; CHECK: middle.latch:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
;
; TW16-LABEL: @reject_sibling_subloops_sum_exceeds_tripwidth(
; TW16: middle.latch:
; TW16-NOT: outer.latch:
; TW16: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; TW16-NEXT: br i1 %mid.done, label %outer.latch, label %middle.header
define i64 @reject_sibling_subloops_sum_exceeds_tripwidth(ptr %p, i64 %n, i64 %k1, i64 %k2) gc "cangjie" {
entry:
  %pos0 = icmp sgt i64 %n, 0
  br i1 %pos0, label %outer.header, label %exit

outer.header:
  %count = phi i64 [ %n, %entry ], [ %sub_count, %outer.latch ]
  %o.outer = phi i64 [ 0, %entry ], [ %o.end, %outer.latch ]
  %acc.outer = phi i64 [ 0, %entry ], [ %acc.mid, %outer.latch ]
  %line = call i64 @llvm.smin.i64(i64 %count, i64 40)
  %sub_count = sub nsw i64 %count, %line
  %o.end = add i64 %o.outer, %line
  br label %middle.header

middle.header:
  %o = phi i64 [ %o.outer, %outer.header ], [ %o.next, %middle.latch ]
  %acc = phi i64 [ %acc.outer, %outer.header ], [ %acc.mid, %middle.latch ]
  br label %sub1

sub1:
  %j1 = phi i64 [ 0, %middle.header ], [ %j1.next, %sub1 ]
  %a1 = phi i64 [ %acc, %middle.header ], [ %a1.next, %sub1 ]
  %g1 = getelementptr i64, ptr %p, i64 %j1
  %v1 = load i64, ptr %g1, align 8
  %a1.next = add i64 %a1, %v1
  %j1.next = add nuw nsw i64 %j1, 1
  %d1 = icmp eq i64 %j1.next, %k1
  br i1 %d1, label %sub2.pre, label %sub1

sub2.pre:
  br label %sub2

sub2:
  %j2 = phi i64 [ 0, %sub2.pre ], [ %j2.next, %sub2 ]
  %a2 = phi i64 [ %a1.next, %sub2.pre ], [ %a2.next, %sub2 ]
  %g2 = getelementptr i64, ptr %p, i64 %j2
  %v2 = load i64, ptr %g2, align 8
  %a2.next = add i64 %a2, %v2
  %j2.next = add nuw nsw i64 %j2, 1
  %d2 = icmp eq i64 %j2.next, %k2
  br i1 %d2, label %middle.latch, label %sub2

middle.latch:
  %acc.mid = add i64 %a2.next, 1
  %o.next = add i64 %o, 1
  %mid.done = icmp eq i64 %o.next, %o.end
  br i1 %mid.done, label %outer.latch, label %middle.header

outer.latch:
  %more = icmp sgt i64 %sub_count, 0
  br i1 %more, label %outer.header, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %acc.mid, %outer.latch ]
  ret i64 %res
}
