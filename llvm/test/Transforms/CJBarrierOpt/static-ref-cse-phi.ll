; RUN: opt -passes=cj-barrier-opt -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-opt -cj-static-ref-cse=false -S < %s | FileCheck %s --check-prefix=DISABLED

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

@G = global ptr addrspace(1) null, align 8
@H = global ptr addrspace(1) null, align 8
@G_struct = global { ptr addrspace(1), ptr addrspace(1) } zeroinitializer, align 8

; Positive 1: Same-block dominating gcread.static.ref forwards across non-clobbering
; safepoint poll, heap barriers, alloca store, and distinct-global static write.
; CHECK-LABEL: define ptr addrspace(1) @pos_dominating_read_across_safe_ops(
; CHECK: %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
; CHECK-NOT: @llvm.cj.gcread.static.ref(ptr @G)
; CHECK: ret ptr addrspace(1) %r1
; DISABLED-LABEL: define ptr addrspace(1) @pos_dominating_read_across_safe_ops(
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
; DISABLED: @llvm.cj.gcread.static.ref(ptr @G)
define ptr addrspace(1) @pos_dominating_read_across_safe_ops(ptr addrspace(1) %obj, ptr addrspace(1) %val) gc "cangjie" {
entry:
  %tmp = alloca i64, align 8
  %r1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @G)
  call cangjiegccc void @CJ_MCC_HandleSafepoint()
  store i64 42, ptr %tmp, align 8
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

declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare void @llvm.cj.gcwrite.static.ref(ptr addrspace(1), ptr)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1))
declare cangjiegccc void @CJ_MCC_HandleSafepoint() #0
declare ptr addrspace(1) @init_singleton()
declare void @cold_raise()
declare void @may_modify_global()

attributes #0 = { "gc-safepoint" }
!0 = !{}
