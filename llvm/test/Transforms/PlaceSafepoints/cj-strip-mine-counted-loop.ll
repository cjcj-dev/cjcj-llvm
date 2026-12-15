; RUN: opt --cangjie-pipeline -passes=place-safepoints -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=place-safepoints -cj-strip-mine-chunk-bits=0 -verify-each -S %s | FileCheck %s --check-prefix=OFF
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=GC
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -S %s | llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -O2 -print-after=cj-barrier-lowering -o /dev/null 2>&1 | FileCheck %s --check-prefix=BARRIER

; 1. Single-block loop with multiple PHIs, memory writes, non-zero Init,
;    SLT latch, and gc-leaf intrinsic (nbody inner loop shape).
; CHECK-LABEL: @nbody_inner(
; CHECK: %strip.init = freeze i64 %start
; CHECK: %strip.limit = freeze i64 %n
; CHECK: strip.chunk:
; CHECK: %strip.start = phi i64 [ %strip.init, %entry ], [ %next, %strip.poll.backedge ]
; CHECK: %acc.strip = phi double [ %init_sum, %entry ], [ %acc2, %strip.poll.backedge ]
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: icmp slt i64 %strip.first, %strip.limit
; CHECK: call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: loop:
; CHECK: %i = phi i64 [ %strip.start, %strip.chunk ], [ %next, %loop ]
; CHECK: %acc = phi double [ %acc.strip, %strip.chunk ], [ %acc2, %loop ]
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: %strip.done = icmp eq i64 %next, %strip.stop
; CHECK: br i1 %strip.done, label %strip.poll, label %loop
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp slt i64 %next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT: br label %strip.chunk
;
; OFF-LABEL: @nbody_inner(
; OFF-NOT: strip.chunk
; OFF: loop:
; OFF: @CJ_MCC_HandleSafepoint
;
; GC-LABEL: @nbody_inner(
; GC: strip.chunk:
; GC: phi ptr addrspace(1)
; GC: loop:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
; GC: @llvm.cj.gc.statepoint
; GC: @llvm.cj.gc.relocate
;
; BARRIER-LABEL: define double @nbody_inner(
; BARRIER: strip.chunk:
; BARRIER: cj.gcdata.loop.init
; BARRIER: cj.loadbadmask.loop.init
; BARRIER: loop:
; BARRIER: %cj.loadbadmask.loop = phi i64
; BARRIER-NOT: @CJ_MCC_HandleSafepoint
; BARRIER-NOT: @llvm.cj.gc.statepoint
; BARRIER: strip.poll.backedge:
; BARRIER: @llvm.cj.gc.statepoint
define double @nbody_inner(ptr addrspace(1) %arr, ptr addrspace(1) %dst, i64 %start, i64 %n, double %init_sum) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ %start, %entry ], [ %next, %loop ]
  %acc = phi double [ %init_sum, %entry ], [ %acc2, %loop ]
  %slot = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %arr, i64 %i
  %obj = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %arr, ptr addrspace(1) %slot)
  %val = load double, ptr addrspace(1) %obj, align 8
  %sq = call fast double @llvm.sqrt.f64(double %val)
  %acc2 = fadd fast double %acc, %sq
  %out = getelementptr inbounds double, ptr addrspace(1) %dst, i64 %i
  store double %acc2, ptr addrspace(1) %out, align 8
  %next = add i64 %i, 1
  %cond = icmp slt i64 %next, %n
  br i1 %cond, label %loop, label %exit

exit:
  ret double %acc2
}

; 2. 32-bit IV with SLE predicate (overflow-safe even at Limit == INT_MAX:
;    clamps RawDist to ChunkSize-2 = 1022 and adds 1, no nsw/nuw).
; CHECK-LABEL: @sle_i32_intmax_safe(
; CHECK: strip.chunk:
; CHECK: %strip.start = phi i32 [ %strip.init, %entry ], [ %next, %strip.poll.backedge ]
; CHECK: %strip.first = add i32 %strip.start, 1
; CHECK: %strip.dist = sub i32 %strip.limit, %strip.first
; CHECK: icmp sle i32 %strip.first, %strip.limit
; CHECK: call i32 @llvm.umin.i32(i32 %strip.dist, i32 1022)
; CHECK: add i32 {{.*}}, 1
; CHECK: %strip.stop = add i32 %strip.first, %strip.step
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp sle i32 %next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i32 @sle_i32_intmax_safe(ptr %p, i32 %start, i32 %limit) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i32 [ %start, %entry ], [ %next, %loop ]
  %sum = phi i32 [ 0, %entry ], [ %sum2, %loop ]
  %idx = zext i32 %i to i64
  %gep = getelementptr i32, ptr %p, i64 %idx
  %v = load i32, ptr %gep, align 4
  %sum2 = add i32 %sum, %v
  %next = add i32 %i, 1
  %cond = icmp sle i32 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i32 %sum2
}

; 3. Unsigned ULT and ULE predicates (safe at Limit == 0 and UINT_MAX).
; CHECK-LABEL: @ult_zero_safe(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: icmp ult i64 %strip.first, %strip.limit
; CHECK: call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp ult i64 %next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
define i64 @ult_zero_safe(i64 %start, i64 %limit) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ %start, %entry ], [ %next, %loop ]
  %next = add i64 %i, 1
  %cond = icmp ult i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}

; CHECK-LABEL: @ule_uintmax_safe(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: icmp ule i64 %strip.first, %strip.limit
; CHECK: call i64 @llvm.umin.i64(i64 %strip.dist, i64 1022)
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp ule i64 %next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
define i64 @ule_uintmax_safe(i64 %start, i64 %limit) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ %start, %entry ], [ %next, %loop ]
  %next = add i64 %i, 1
  %cond = icmp ule i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}

; 4. Descending counted loop (step -1, SGT).
; CHECK-LABEL: @descending_sgt(
; CHECK: strip.chunk:
; CHECK: %strip.first = sub i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.first, %strip.limit
; CHECK: icmp sgt i64 %strip.first, %strip.limit
; CHECK: call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK: %strip.stop = sub i64 %strip.first, %strip.step
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp sgt i64 %next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @descending_sgt(ptr %p, i64 %start, i64 %limit) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ %start, %entry ], [ %next, %loop ]
  %sum = phi i64 [ 0, %entry ], [ %sum2, %loop ]
  %gep = getelementptr i64, ptr %p, i64 %i
  %v = load i64, ptr %gep, align 8
  %sum2 = add i64 %sum, %v
  %next = add i64 %i, -1
  %cond = icmp sgt i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %sum2
}

; 5. Guarded SLT loop: when entry is guarded by (start < n) and Init/Limit
;    are noundef, strip.chunk omits the redundant InRange select and clamps
;    RawDist directly. Without noundef, the InRange select is preserved.
; CHECK-LABEL: @guarded_slt_no_select(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK-NOT: select i1
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
define i64 @guarded_slt_no_select(i64 noundef %start, i64 noundef %n) gc "cangjie" {
entry:
  %guard = icmp slt i64 %start, %n
  br i1 %guard, label %preheader, label %exit

preheader:
  br label %loop

loop:
  %i = phi i64 [ %start, %preheader ], [ %next, %loop ]
  %next = add i64 %i, 1
  %cond = icmp slt i64 %next, %n
  br i1 %cond, label %loop, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %next, %loop ]
  ret i64 %res
}

; CHECK-LABEL: @guarded_slt_maybe_undef_keeps_select(
; CHECK: strip.chunk:
; CHECK: icmp slt i64 %strip.first, %strip.limit
; CHECK: %strip.step = select i1
define i64 @guarded_slt_maybe_undef_keeps_select(i64 %start, i64 %n) gc "cangjie" {
entry:
  %guard = icmp slt i64 %start, %n
  br i1 %guard, label %preheader, label %exit

preheader:
  br label %loop

loop:
  %i = phi i64 [ %start, %preheader ], [ %next, %loop ]
  %next = add i64 %i, 1
  %cond = icmp slt i64 %next, %n
  br i1 %cond, label %loop, label %exit

exit:
  %res = phi i64 [ 0, %entry ], [ %next, %loop ]
  ret i64 %res
}

; 6. CRITICAL TTSP SOUNDNESS: Enclosing parent loop MUST keep its own
;    safepoint poll because the strip-mined inner loop only polls on
;    strip.poll.backedge (which does NOT execute when inner trip count <= 1024).
; CHECK-LABEL: @nested_outer_keeps_poll(
; CHECK: strip.chunk:
; CHECK: inner:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll:
; CHECK-NEXT: %inner.cond = icmp slt i64 %j.next, %strip.limit
; CHECK-NEXT: br i1 %inner.cond, label %strip.poll.backedge, label %outer.latch
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT: br label %strip.chunk
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: br i1 %outer.cond, label %outer, label %exit
define i64 @nested_outer_keeps_poll(ptr %p, i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %outer.sum = phi i64 [ 0, %entry ], [ %inner.sum2, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %inner.sum = phi i64 [ %outer.sum, %outer ], [ %inner.sum2, %inner ]
  %gep = getelementptr i64, ptr %p, i64 %j
  %v = load i64, ptr %gep, align 8
  %inner.sum2 = add i64 %inner.sum, %v
  %j.next = add i64 %j, 1
  %inner.cond = icmp slt i64 %j.next, %m
  br i1 %inner.cond, label %inner, label %outer.latch

outer.latch:
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret i64 %inner.sum2
}

; 7. Negative controls: non-gc-leaf call, optsize, or heavy nested loop (>24
;    insts or >2 header PHIs) must NOT strip-mine.
; CHECK-LABEL: @reject_non_leaf_call(
; CHECK-NOT: strip.chunk
; CHECK: loop:
; CHECK: call void @external_may_safepoint()
define void @reject_non_leaf_call(i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  call void @external_may_safepoint()
  %next = add i64 %i, 1
  %cond = icmp slt i64 %next, %n
  br i1 %cond, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: @reject_optsize(
; CHECK-NOT: strip.chunk
; CHECK: loop:
; CHECK: @CJ_MCC_HandleSafepoint
define i64 @reject_optsize(i64 %n) optsize gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %next = add i64 %i, 1
  %cond = icmp slt i64 %next, %n
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}

; CHECK-LABEL: @reject_nested_heavy_loop(
; CHECK-NOT: strip.chunk
; CHECK: inner:
; CHECK: @CJ_MCC_HandleSafepoint
define double @reject_nested_heavy_loop(ptr %p, i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %a0 = phi double [ 0.0, %entry ], [ %s1, %outer.latch ]
  %b0 = phi double [ 1.0, %entry ], [ %s2, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %s1 = phi double [ %a0, %outer ], [ %t1, %inner ]
  %s2 = phi double [ %b0, %outer ], [ %t2, %inner ]
  %gep = getelementptr double, ptr %p, i64 %j
  %v = load double, ptr %gep, align 8
  %t1 = fadd fast double %s1, %v
  %t2 = fmul fast double %s2, %v
  %j.next = add i64 %j, 1
  %inner.cond = icmp slt i64 %j.next, %m
  br i1 %inner.cond, label %inner, label %outer.latch

outer.latch:
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  %res = fadd fast double %s1, %s2
  ret double %res
}

; 8. Nested multi-block (4-block) non-FP managed reference-scan loop
;    (Astar::search ArrayList scan shape: header+nullcheck -> cmp x -> cmp y ->
;    latch): MUST strip-mine so LoadBadMask hoists into strip.chunk and
;    per-iteration safepoint / GC pointer relocations move to strip.poll.backedge,
;    while the outer loop retains its own poll for bounded TTSP.
; CHECK-LABEL: @nested_multiblock_ref_scan(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK: inner.header:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: inner.latch:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: %strip.done = icmp eq i64 %j.next, %strip.stop
; CHECK: br i1 %strip.done, label %strip.poll, label %inner.header
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
;
; GC-LABEL: @nested_multiblock_ref_scan(
; GC: strip.chunk:
; GC: inner.header:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: inner.latch:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
; GC: @llvm.cj.gc.statepoint
;
; BARRIER-LABEL: define i64 @nested_multiblock_ref_scan(
; BARRIER: strip.chunk:
; BARRIER: cj.gcdata.loop.init
; BARRIER: cj.loadbadmask.loop.init
; BARRIER: inner.header:
; BARRIER-NOT: @CJ_MCC_HandleSafepoint
; BARRIER-NOT: @llvm.cj.gc.statepoint
; BARRIER: strip.poll.backedge:
; BARRIER: @llvm.cj.gc.statepoint
define i64 @nested_multiblock_ref_scan(ptr addrspace(1) %arr, i64 %n, i64 %m, i64 %tx, i64 %ty) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %hits = phi i64 [ 0, %entry ], [ %hits.next, %outer.latch ]
  br label %inner.header

inner.header:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner.latch ]
  %slot = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %arr, i64 %j
  %node = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %arr, ptr addrspace(1) %slot)
  %j.next = add nuw nsw i64 %j, 1
  %is.null = icmp eq ptr addrspace(1) %node, null
  br i1 %is.null, label %outer.latch, label %cmp.x

cmp.x:
  %px = getelementptr inbounds i64, ptr addrspace(1) %node, i64 1
  %vx = load i64, ptr addrspace(1) %px, align 8
  %eq.x = icmp eq i64 %vx, %tx
  br i1 %eq.x, label %cmp.y, label %inner.latch

cmp.y:
  %py = getelementptr inbounds i64, ptr addrspace(1) %node, i64 2
  %vy = load i64, ptr addrspace(1) %py, align 8
  %eq.y = icmp eq i64 %vy, %ty
  br i1 %eq.y, label %outer.latch, label %inner.latch

inner.latch:
  %inner.done = icmp eq i64 %j.next, %m
  br i1 %inner.done, label %outer.latch, label %inner.header

outer.latch:
  %found = phi i64 [ 0, %inner.header ], [ 1, %cmp.y ], [ 0, %inner.latch ]
  %hits.next = add i64 %hits, %found
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret i64 %hits.next
}

; 9. Negative control (nbody advance() shape): nested FP-heavy 1-block loop
;    (>24 insts) MUST remain rejected EVEN WHEN it contains gcread.ref!
; CHECK-LABEL: @reject_nested_fp_heavy_with_gcread(
; CHECK-NOT: strip.chunk
; CHECK: inner:
; CHECK: @CJ_MCC_HandleSafepoint
define void @reject_nested_fp_heavy_with_gcread(ptr addrspace(1) %bodies, i64 %n, double %dt) gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %i.next = add nuw nsw i64 %i, 1
  %slot.i = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %bodies, i64 %i
  %bi = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %bodies, ptr addrspace(1) %slot.i)
  %xi = load double, ptr addrspace(1) %bi, align 8
  %pyi = getelementptr inbounds double, ptr addrspace(1) %bi, i64 1
  %yi = load double, ptr addrspace(1) %pyi, align 8
  %pzi = getelementptr inbounds double, ptr addrspace(1) %bi, i64 2
  %zi = load double, ptr addrspace(1) %pzi, align 8
  br label %inner

inner:
  %j = phi i64 [ %i.next, %outer ], [ %j.next, %inner ]
  %slot.j = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %bodies, i64 %j
  %bj = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %bodies, ptr addrspace(1) %slot.j)
  %xj = load double, ptr addrspace(1) %bj, align 8
  %pyj = getelementptr inbounds double, ptr addrspace(1) %bj, i64 1
  %yj = load double, ptr addrspace(1) %pyj, align 8
  %pzj = getelementptr inbounds double, ptr addrspace(1) %bj, i64 2
  %zj = load double, ptr addrspace(1) %pzj, align 8
  %dx = fsub fast double %xi, %xj
  %dy = fsub fast double %yi, %yj
  %dz = fsub fast double %zi, %zj
  %dx2 = fmul fast double %dx, %dx
  %dy2 = fmul fast double %dy, %dy
  %dz2 = fmul fast double %dz, %dz
  %s1 = fadd fast double %dx2, %dy2
  %dsq = fadd fast double %s1, %dz2
  %dist = call fast double @llvm.sqrt.f64(double %dsq)
  %d3 = fmul fast double %dist, %dsq
  %mag = fdiv fast double %dt, %d3
  %ux = fmul fast double %dx, %mag
  %uy = fmul fast double %dy, %mag
  %uz = fmul fast double %dz, %mag
  %pvx = getelementptr inbounds double, ptr addrspace(1) %bj, i64 3
  %vx = load double, ptr addrspace(1) %pvx, align 8
  %vx2 = fadd fast double %vx, %ux
  store double %vx2, ptr addrspace(1) %pvx, align 8
  %pvy = getelementptr inbounds double, ptr addrspace(1) %bj, i64 4
  %vy = load double, ptr addrspace(1) %pvy, align 8
  %vy2 = fadd fast double %vy, %uy
  store double %vy2, ptr addrspace(1) %pvy, align 8
  %pvz = getelementptr inbounds double, ptr addrspace(1) %bj, i64 5
  %vz = load double, ptr addrspace(1) %pvz, align 8
  %vz2 = fadd fast double %vz, %uz
  store double %vz2, ptr addrspace(1) %pvz, align 8
  %j.next = add nuw nsw i64 %j, 1
  %inner.cond = icmp slt i64 %j.next, %n
  br i1 %inner.cond, label %inner, label %outer.latch

outer.latch:
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret void
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare double @llvm.sqrt.f64(double)
declare void @external_may_safepoint()
