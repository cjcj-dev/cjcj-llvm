; RUN: opt -passes=cj-barrier-opt -verify-each -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-opt -cj-static-ref-cse=false -verify-each -S < %s | FileCheck %s --check-prefix=DISABLED

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@G = global ptr addrspace(1) null, align 8
@H = global ptr addrspace(1) null, align 8
@G_struct = global { ptr addrspace(1), ptr addrspace(1) } zeroinitializer, align 8

; Positive 1: Same-block dominating gcread.static.ref forwards across non-clobbering
; safepoint poll, fresh-heap allocation write, alloca store, and distinct-global write.
; CHECK-LABEL: define ptr addrspace(1) @pos_dominating_read_across_safe_ops(
; CHECK: %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: ret ptr addrspace(1) %r1
; DISABLED-LABEL: define ptr addrspace(1) @pos_dominating_read_across_safe_ops(
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @pos_dominating_read_across_safe_ops(ptr %ti, ptr addrspace(1) %val) gc "cangjie" {
entry:
  %tmp = alloca i64, align 8
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call cangjiegccc void @CJ_MCC_HandleSafepoint()
  store i64 42, ptr %tmp, align 8
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %ti, i32 24)
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %obj, i64 1
  %f = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %val, ptr addrspace(1) %obj, ptr addrspace(1) %slot)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %f, ptr @H)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; Positive 2: gcwrite.static.ref forwards stored value directly to subsequent read.
; CHECK-LABEL: define ptr addrspace(1) @pos_write_to_read_forward(
; CHECK: call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %v, ptr @G)
; CHECK-NOT: @llvm.cj.gcread.static.ref
; CHECK: ret ptr addrspace(1) %v
define ptr addrspace(1) @pos_write_to_read_forward(ptr addrspace(1) %v) gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %v, ptr @G)
  %r = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r
}

; Positive 3: Lazy-singleton diamond + loop with inlined second lazy-singleton check.
; The first singleton check merges into a non-null PHI; the second check inside the
; loop is forwarded, its null-check branch folded, and its cold init block eliminated.
; CHECK-LABEL: define i64 @pos_lazy_singleton_diamond_and_loop(
; CHECK: %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call ptr addrspace(1) @init_singleton()
; CHECK: call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %newobj, ptr @G)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK-NOT: @init_singleton()
; CHECK: ret i64
; DISABLED-LABEL: define i64 @pos_lazy_singleton_diamond_and_loop(
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
define i64 @pos_lazy_singleton_diamond_and_loop(i64 %n) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G), !untrusted_ref !0
  call cangjiegccc void @CJ_MCC_HandleSafepoint()
  %c1 = icmp eq ptr addrspace(1) %r1, null
  br i1 %c1, label %init1, label %merge1

init1:
  %newobj = call ptr addrspace(1) @init_singleton()
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %newobj, ptr @G)
  %r1b = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G), !untrusted_ref !0
  %c1b = icmp eq ptr addrspace(1) %r1b, null
  br i1 %c1b, label %raise1, label %merge1

raise1:
  call void @cold_raise()
  unreachable

merge1:
  %s1 = phi ptr addrspace(1) [ %r1, %entry ], [ %r1b, %init1 ]
  br label %loop

loop:
  %i = phi i64 [ 0, %merge1 ], [ %inc, %merge2 ]
  %sum = phi i64 [ 0, %merge1 ], [ %sum2, %merge2 ]
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G), !untrusted_ref !0
  %c2 = icmp eq ptr addrspace(1) %r2, null
  br i1 %c2, label %init2, label %merge2

init2:
  %newobj2 = call ptr addrspace(1) @init_singleton()
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %newobj2, ptr @G)
  %r2b = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G), !untrusted_ref !0
  %c2b = icmp eq ptr addrspace(1) %r2b, null
  br i1 %c2b, label %raise2, label %merge2

raise2:
  call void @cold_raise()
  unreachable

merge2:
  %s2 = phi ptr addrspace(1) [ %r2, %loop ], [ %r2b, %init2 ]
  %gep = getelementptr inbounds ptr, ptr addrspace(1) %s2, i64 2
  %val = load i64, ptr addrspace(1) %gep, align 8
  %sum2 = add i64 %sum, %val
  %inc = add i64 %i, 1
  %done = icmp slt i64 %inc, %n
  br i1 %done, label %loop, label %exit

exit:
  ret i64 %sum2
}

; P0-2 Regression: Forwarded gcread(@G) stored via gcwrite(@H) and re-read from @H
; must resolve the replacement chain cleanly without referencing a freed Instruction*.
; CHECK-LABEL: define ptr addrspace(1) @pos_p0_2_chained_forwarded_write(
; CHECK: %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %r1, ptr @H)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @H)
; CHECK: ret ptr addrspace(1) %r1
define ptr addrspace(1) @pos_p0_2_chained_forwarded_write() gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %r2, ptr @H)
  %r3 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @H)
  ret ptr addrspace(1) %r3
}

; P0-2b Regression: Disjoint field write on addrspacecast'd global struct does not clobber field 0.
; CHECK-LABEL: define ptr addrspace(1) @pos_disjoint_global_struct_as1_write(
; CHECK: %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G_struct)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @G_struct)
; CHECK: ret ptr addrspace(1) %r1
define ptr addrspace(1) @pos_disjoint_global_struct_as1_write(ptr addrspace(1) %v) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G_struct)
  %g_as1 = addrspacecast ptr @G_struct to ptr addrspace(1)
  %f1 = getelementptr inbounds { ptr addrspace(1), ptr addrspace(1) }, ptr addrspace(1) %g_as1, i64 0, i32 1
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %f1)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G_struct)
  ret ptr addrspace(1) %r2
}

; Negative 1: Intervening unknown call MAY write @G -> MUST NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_clobbering_call(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call void @may_modify_global()
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_clobbering_call() gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @may_modify_global()
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; Negative 2: Intervening gcwrite.static.ref to unknown AS0 pointer MAY alias @G -> MUST NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_aliasing_static_write(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %v, ptr %unknown_slot)
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_aliasing_static_write(ptr %unknown_slot, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %v, ptr %unknown_slot)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; Negative 3: Intervening store to unknown AS0 pointer MAY alias @G -> MUST NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_aliasing_raw_store(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: store ptr addrspace(1) %v, ptr %unknown_slot
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_aliasing_raw_store(ptr %unknown_slot, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  store ptr addrspace(1) %v, ptr %unknown_slot, align 8
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; Negative 4: Intervening fence / atomic / volatile barrier MUST NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_fence_and_volatile(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: fence acquire
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: load volatile i64
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_fence_and_volatile(ptr %flag) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  fence acquire
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  %v = load volatile i64, ptr %flag, align 8
  %r3 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r3
}

; Negative 5: Loop with a clobbering call on the backedge MUST NOT forward preheader read.
; CHECK-LABEL: define ptr addrspace(1) @neg_loop_backedge_clobber(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: loop:
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call void @may_modify_global()
define ptr addrspace(1) @neg_loop_backedge_clobber(i64 %n) gc "cangjie" {
entry:
  %r0 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @may_modify_global()
  %inc = add i64 %i, 1
  %cont = icmp slt i64 %inc, %n
  br i1 %cont, label %loop, label %exit

exit:
  ret ptr addrspace(1) %r1
}

; P0-1a Negative: Inlined `struct mut` write via addrspacecast(@G_struct) + cj.gcwrite.ref
; MUST clobber @G_struct field 0 and MUST NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_p0_1_addrspacecast_gcwrite_ref(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G_struct)
; CHECK: @llvm.cj.gcwrite.ref(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G_struct)
define ptr addrspace(1) @neg_p0_1_addrspacecast_gcwrite_ref(ptr addrspace(1) %v) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G_struct)
  %g_as1 = addrspacecast ptr @G_struct to ptr addrspace(1)
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) inttoptr (i64 1 to ptr addrspace(1)), ptr addrspace(1) %g_as1)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G_struct)
  ret ptr addrspace(1) %r2
}

; P0-1b Negative: Inlined `struct mut` AS1 raw scalar store via addrspacecast(@G) MUST clobber @G.
; CHECK-LABEL: define ptr addrspace(1) @neg_p0_1_addrspacecast_as1_store(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: store i64 0, ptr addrspace(1) %g_as1
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_p0_1_addrspacecast_as1_store() gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  %g_as1 = addrspacecast ptr @G to ptr addrspace(1)
  store i64 0, ptr addrspace(1) %g_as1, align 8
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; P0-1b2 Negative: AS1 memset via addrspacecast(@G) MUST clobber @G.
; CHECK-LABEL: define ptr addrspace(1) @neg_p0_1_addrspacecast_as1_memset(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: call void @llvm.memset.p1.i64(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_p0_1_addrspacecast_as1_memset() gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  %g_as1 = addrspacecast ptr @G to ptr addrspace(1)
  call void @llvm.memset.p1.i64(ptr addrspace(1) %g_as1, i8 0, i64 8, i1 false)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; P0-1c Negative: Unknown AS1 Argument write (may be addrspacecast(@G) from struct mut caller)
; MUST fail-closed and NOT forward.
; CHECK-LABEL: define ptr addrspace(1) @neg_p0_1_unknown_as1_arg_write(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: @llvm.cj.gcwrite.ref(
; CHECK: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @neg_p0_1_unknown_as1_arg_write(ptr addrspace(1) %mut_this, ptr addrspace(1) %v) gc "cangjie" {
entry:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %mut_this, ptr addrspace(1) %mut_this)
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  ret ptr addrspace(1) %r2
}

; P0-3 Negative: Loop backedge writes null to @G after an intervening clobber in header.
; OutEdge(header -> check) stays Bottom on Pass 2, so Forwarded[%r] degradation MUST
; re-enqueue %check and preserve the reachable %handle_null block!
; CHECK-LABEL: define i64 @neg_p0_3_loop_clobber_preserves_null_handler(
; CHECK: check:
; CHECK: %c = icmp eq ptr addrspace(1)
; CHECK: br i1 %c, label %handle_null, label %latch
; CHECK: handle_null:
; CHECK: call void @cold_raise()
define i64 @neg_p0_3_loop_clobber_preserves_null_handler(ptr %ti) gc "cangjie" {
entry:
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr %ti, i32 24)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %obj, ptr @G)
  br label %header

header:
  %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %r = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call void @may_modify_global()
  br label %check

check:
  %c = icmp eq ptr addrspace(1) %r, null
  br i1 %c, label %handle_null, label %latch

handle_null:
  call void @cold_raise()
  ret i64 %i

latch:
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) null, ptr @G)
  %inc = add i64 %i, 1
  %cont = icmp slt i64 %inc, 10
  br i1 %cont, label %header, label %exit

exit:
  ret i64 %inc
}

; P0-4 Negative: Mutually-cyclic merge (m1 <-> m2) where one incoming value on m1
; cannot be materialized cleanly (invoke value does not dominate its unwind edge,
; or type/dominance mismatch). Transaction rollback must leave zero poison PHIs.
; CHECK-LABEL: define ptr addrspace(1) @neg_p0_4_cyclic_merge_rollback(
; CHECK-NOT: poison
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @neg_p0_4_cyclic_merge_rollback(i1 %c0, i1 %c1, i1 %c2, ptr addrspace(1) %a, ptr addrspace(1) %b) gc "cangjie" personality ptr @__gxx_personality_v0 {
entry:
  br i1 %c0, label %inv_bb, label %seed_b

inv_bb:
  %inv_val = invoke ptr addrspace(1) @readonly_may_throw()
          to label %inv_ok unwind label %inv_lpad

inv_ok:
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %inv_val, ptr @G)
  br label %m1

inv_lpad:
  %lp = landingpad { ptr, i32 }
          cleanup
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %a, ptr @G)
  br label %m1

seed_b:
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %b, ptr @G)
  br label %m2

m1:
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  br i1 %c1, label %m2, label %exit1

m2:
  %r2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  br i1 %c2, label %m1, label %exit2

exit1:
  ret ptr addrspace(1) %r1

exit2:
  ret ptr addrspace(1) %r2
}

declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare void @llvm.cj.gcwrite.static.ref(ptr addrspace(1), ptr)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1))
declare void @llvm.memset.p1.i64(ptr addrspace(1), i8, i64, i1)
declare cangjiegccc void @CJ_MCC_HandleSafepoint() #0
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @init_singleton()
declare void @cold_raise()
declare void @may_modify_global()
declare ptr addrspace(1) @readonly_may_throw() #1
declare i32 @__gxx_personality_v0(...)

attributes #0 = { "gc-safepoint" }
attributes #1 = { readonly }
!0 = !{}
