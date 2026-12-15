; RUN: opt --cangjie-pipeline -passes=place-safepoints -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=place-safepoints -cj-strip-mine-chunk-bits=28 -verify-each -S %s | FileCheck %s --check-prefix=CHUNK28
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=GC

; 1. Power-of-2 step (+4), ICMP_NE, noundef aligned Limit (vector.body shape).
;    Alignment is guaranteed without needing a runtime mask on RawDist.
; CHECK-LABEL: @vec_step4_ne_noundef(
; CHECK: %strip.limit = freeze i64 %n.vec
; CHECK: strip.chunk:
; CHECK: %strip.start = phi i64 [ 0, %vector.ph ], [ %index.next, %strip.poll.backedge ]
; CHECK: %strip.first = add i64 %strip.start, 4
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK-NOT: strip.dist.aligned
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 4092)
; CHECK-NOT: select i1
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: %strip.done = icmp eq i64 %index.next, %strip.stop
; CHECK: br i1 %strip.done, label %strip.poll, label %vector.body
; CHECK: strip.poll:
; CHECK-NEXT: %exit.cond = icmp eq i64 %index.next, %strip.limit
; CHECK-NEXT: br i1 %exit.cond, label %middle.block, label %strip.poll.backedge
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT: br label %strip.chunk
;
; GC-LABEL: @vec_step4_ne_noundef(
; GC: strip.chunk:
; GC: phi ptr addrspace(1)
; GC: vector.body:
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
; GC: @llvm.cj.gc.statepoint
; GC: @llvm.cj.gc.relocate
define double @vec_step4_ne_noundef(ptr addrspace(1) %arr, i64 noundef %n) gc "cangjie" {
entry:
  %n.vec = and i64 %n, -4
  %cmp = icmp eq i64 %n.vec, 0
  br i1 %cmp, label %exit, label %vector.ph

vector.ph:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %vector.ph ], [ %index.next, %vector.body ]
  %vec.phi = phi <2 x double> [ zeroinitializer, %vector.ph ], [ %sum, %vector.body ]
  %gep = getelementptr inbounds double, ptr addrspace(1) %arr, i64 %index
  %v = load <2 x double>, ptr addrspace(1) %gep, align 8
  %sum = fadd fast <2 x double> %vec.phi, %v
  %index.next = add nuw nsw i64 %index, 4
  %exit.cond = icmp eq i64 %index.next, %n.vec
  br i1 %exit.cond, label %middle.block, label %vector.body

middle.block:
  %elt = extractelement <2 x double> %sum, i32 0
  br label %exit

exit:
  %res = phi double [ 0.0, %entry ], [ %elt, %middle.block ]
  ret double %res
}

; 2. Power-of-2 step (+4), ICMP_NE, without noundef (Cangjie array-length load):
;    emits strip.dist.aligned mask to guarantee bounded inner TTSP even if
;    freeze materializes an unaligned value from poison.
; CHECK-LABEL: @vec_step4_ne_maybe_undef(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 4
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: %strip.dist.aligned = and i64 %strip.dist, -4
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist.aligned, i64 4092)
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @vec_step4_ne_maybe_undef(i64 %n) gc "cangjie" {
entry:
  %n.vec = and i64 %n, -4
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %index.next = add i64 %index, 4
  %exit.cond = icmp eq i64 %index.next, %n.vec
  br i1 %exit.cond, label %exit, label %vector.body

exit:
  ret i64 %index.next
}

; 3. Power-of-2 step (+2), ICMP_ULT (navier-stroke addFields / fannkuch shape).
; CHECK-LABEL: @vec_step2_ult(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 2
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: %strip.dist.aligned = and i64 %strip.dist, -2
; CHECK: icmp ult i64 %strip.first, %strip.limit
; CHECK: call i64 @llvm.umin.i64(i64 %strip.dist.aligned, i64 2046)
; CHECK: %strip.step = select i1
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll:
; CHECK-NEXT: %cond = icmp ult i64 %index.next, %strip.limit
; CHECK-NEXT: br i1 %cond, label %strip.poll.backedge, label %exit
define i64 @vec_step2_ult(i64 %n) gc "cangjie" {
entry:
  %n.vec = and i64 %n, -2
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %index.next = add nuw i64 %index, 2
  %cond = icmp ult i64 %index.next, %n.vec
  br i1 %cond, label %vector.body, label %exit

exit:
  ret i64 %index.next
}

; 4. Non-zero Init with Limit = Init + aligned offset (step +16).
; CHECK-LABEL: @vec_step16_offset_limit(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 16
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK-NOT: strip.dist.aligned
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 16368)
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @vec_step16_offset_limit(i64 noundef %start, i64 noundef %n) gc "cangjie" {
entry:
  %aligned = and i64 %n, -16
  %limit = add i64 %start, %aligned
  br label %vector.body

vector.body:
  %index = phi i64 [ %start, %entry ], [ %index.next, %vector.body ]
  %index.next = add i64 %index, 16
  %cond = icmp ne i64 %index.next, %limit
  br i1 %cond, label %vector.body, label %exit

exit:
  ret i64 %index.next
}

; 5. Descending power-of-2 step (-64), ICMP_NE.
; CHECK-LABEL: @vec_step64_descending_ne(
; CHECK: strip.chunk:
; CHECK: %strip.first = sub i64 %strip.start, 64
; CHECK: %strip.dist = sub i64 %strip.first, %strip.limit
; CHECK-NOT: strip.dist.aligned
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 65472)
; CHECK: %strip.stop = sub i64 %strip.first, %strip.step
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define i64 @vec_step64_descending_ne(i64 noundef %n) gc "cangjie" {
entry:
  %start = and i64 %n, -64
  br label %vector.body

vector.body:
  %index = phi i64 [ %start, %entry ], [ %index.next, %vector.body ]
  %index.next = add i64 %index, -64
  %cond = icmp ne i64 %index.next, 0
  br i1 %cond, label %vector.body, label %exit

exit:
  ret i64 %index.next
}

; 6. Nested vectorized loop (spectralnorm shape: 4 header PHIs, step +4):
;    inner vector.body IS strip-mined, while outer loop retains its poll for
;    bounded TTSP.
; CHECK-LABEL: @nested_vec_step4_spectralnorm(
; CHECK: strip.chunk:
; CHECK: %strip.first = add i64 %strip.start, 4
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 4092)
; CHECK: vector.body:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK: outer.latch:
; CHECK: call cangjiegccc void @CJ_MCC_HandleSafepoint()
define double @nested_vec_step4_spectralnorm(ptr addrspace(1) %u, i64 noundef %n, i64 noundef %m) gc "cangjie" {
entry:
  %n.vec = and i64 %m, -4
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  %acc = phi double [ 0.0, %entry ], [ %acc.next, %outer.latch ]
  br label %vector.ph

vector.ph:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %vector.ph ], [ %index.next, %vector.body ]
  %vec.phi0 = phi <2 x double> [ zeroinitializer, %vector.ph ], [ %s0, %vector.body ]
  %vec.phi1 = phi <2 x double> [ zeroinitializer, %vector.ph ], [ %s1, %vector.body ]
  %vec.ind = phi <2 x i64> [ <i64 0, i64 1>, %vector.ph ], [ %vec.ind.next, %vector.body ]
  %gep0 = getelementptr inbounds double, ptr addrspace(1) %u, i64 %index
  %v0 = load <2 x double>, ptr addrspace(1) %gep0, align 8
  %gep1 = getelementptr inbounds double, ptr addrspace(1) %gep0, i64 2
  %v1 = load <2 x double>, ptr addrspace(1) %gep1, align 8
  %d0 = sitofp <2 x i64> %vec.ind to <2 x double>
  %q0 = fdiv fast <2 x double> %v0, %d0
  %q1 = fdiv fast <2 x double> %v1, %d0
  %s0 = fadd fast <2 x double> %vec.phi0, %q0
  %s1 = fadd fast <2 x double> %vec.phi1, %q1
  %index.next = add nuw nsw i64 %index, 4
  %vec.ind.next = add <2 x i64> %vec.ind, <i64 4, i64 4>
  %exit.vec = icmp eq i64 %index.next, %n.vec
  br i1 %exit.vec, label %outer.latch, label %vector.body

outer.latch:
  %comb = fadd fast <2 x double> %s0, %s1
  %e0 = extractelement <2 x double> %comb, i32 0
  %acc.next = fadd fast double %acc, %e0
  %i.next = add i64 %i, 1
  %outer.cond = icmp slt i64 %i.next, %n
  br i1 %outer.cond, label %outer, label %exit

exit:
  ret double %acc.next
}

; 7. 32-bit IV with step +64 and huge -cj-strip-mine-chunk-bits=28:
;    EffChunkBits must clamp to 32 - 6 - 1 = 25 (MaxStep = 2147483584, no wrap).
; CHUNK28-LABEL: @vec_i32_step64_chunk_clamp(
; CHUNK28: strip.chunk:
; CHUNK28: %strip.first = add i32 %strip.start, 64
; CHUNK28: call i32 @llvm.umin.i32(i32 %strip.dist, i32 2147483584)
; CHUNK28: %strip.stop = add i32 %strip.first, %strip.step
define i32 @vec_i32_step64_chunk_clamp(i32 noundef %start, i32 noundef %n) gc "cangjie" {
entry:
  %aligned = and i32 %n, -64
  %limit = add i32 %start, %aligned
  br label %vector.body

vector.body:
  %index = phi i32 [ %start, %entry ], [ %index.next, %vector.body ]
  %index.next = add i32 %index, 64
  %cond = icmp slt i32 %index.next, %limit
  br i1 %cond, label %vector.body, label %exit

exit:
  ret i32 %index.next
}

; 8. Negative controls: non-divisible Limit, non-pow2 step, step > 64, and
;    non-strict ULE with step > 1 must NOT strip-mine.
; CHECK-LABEL: @reject_non_divisible_limit(
; CHECK-NOT: strip.chunk
; CHECK: vector.body:
; CHECK: @CJ_MCC_HandleSafepoint
define i64 @reject_non_divisible_limit(i64 noundef %n) gc "cangjie" {
entry:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %index.next = add i64 %index, 4
  %cond = icmp ne i64 %index.next, %n
  br i1 %cond, label %vector.body, label %exit

exit:
  ret i64 %index.next
}

; CHECK-LABEL: @reject_non_pow2_step3(
; CHECK-NOT: strip.chunk
; CHECK: loop:
; CHECK: @CJ_MCC_HandleSafepoint
define i64 @reject_non_pow2_step3(i64 noundef %n) gc "cangjie" {
entry:
  %limit = mul i64 %n, 3
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %next = add i64 %i, 3
  %cond = icmp ne i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}

; CHECK-LABEL: @reject_step128_too_large(
; CHECK-NOT: strip.chunk
; CHECK: loop:
; CHECK: @CJ_MCC_HandleSafepoint
define i64 @reject_step128_too_large(i64 noundef %n) gc "cangjie" {
entry:
  %limit = and i64 %n, -128
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %next = add i64 %i, 128
  %cond = icmp ne i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}

; CHECK-LABEL: @reject_pow2_nonstrict_ule(
; CHECK-NOT: strip.chunk
; CHECK: loop:
; CHECK: @CJ_MCC_HandleSafepoint
define i64 @reject_pow2_nonstrict_ule(i64 noundef %n) gc "cangjie" {
entry:
  %limit = and i64 %n, -4
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %next = add i64 %i, 4
  %cond = icmp ule i64 %next, %limit
  br i1 %cond, label %loop, label %exit

exit:
  ret i64 %next
}
