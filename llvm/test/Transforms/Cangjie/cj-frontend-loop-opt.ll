; RUN: opt --cangjie-pipeline -passes='cj-frontend-loop-opt,verify' -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes='default<O2>' -debug-pass-manager -disable-output %s 2>&1 | FileCheck %s --check-prefix=PIPELINE
; RUN: opt --cangjie-pipeline -passes='default<O2>' -S %s | FileCheck %s --check-prefix=O2

; PIPELINE: Running pass: CJFrontendLoopOptPass on checked_sum

%"record.std.core:Array<T>" = type { ptr addrspace(1), i64, i64 }
%"ArrayLayout.std.core:Array<T>" = type { [16 x i8], [0 x %"record.std.core:Array<T>"] }

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)
declare i1 @llvm.expect.i1(i1, i1)
declare void @overflow_trap() noreturn
declare void @bounds_trap() noreturn
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @use_ref(ptr addrspace(1), i64)

; CHECK-LABEL: define i64 @checked_sum(
; CHECK:       checked.sum.loop:
; CHECK:       @llvm.sadd.with.overflow.i64
; CHECK:       checked.sum.fast:
; O2-LABEL:    define i64 @checked_sum(
; O2:          mul nsw i128
; O2:          br i1 {{.*}}, label %checked.sum.fast, label %loop
; O2:          @llvm.sadd.with.overflow.i64
; O2:          checked.sum.fast:
define i64 @checked_sum(i64 %seed, i64 %term, i64 %selector) gc "cangjie" {
entry:
  br label %unrotated

unrotated:
  %u = phi i64 [ 0, %entry ], [ %u.next, %unrotated.latch ]
  %u.done = icmp eq i64 %u, 2
  br i1 %u.done, label %switch.header, label %unrotated.latch

unrotated.latch:
  %u.next = add i64 %u, 1
  br label %unrotated

switch.header:
  %s = phi i64 [ %selector, %unrotated ], [ %s.next, %switch.latch ]
  br label %switch.latch

switch.latch:
  %s.next = add i64 %s, -1
  switch i64 %s.next, label %switch.header [
    i64 0, label %preheader
    i64 1, label %preheader
  ]

preheader:
  br label %loop

loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %latch ]
  %total = phi i64 [ %seed, %preheader ], [ %sum, %latch ]
  %add = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %total, i64 %term)
  %sum = extractvalue { i64, i1 } %add, 0
  %ov = extractvalue { i64, i1 } %add, 1
  %ov.exp = call i1 @llvm.expect.i1(i1 %ov, i1 false)
  br i1 %ov.exp, label %trap, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop

trap:
  call void @overflow_trap()
  unreachable

exit:
  %result = phi i64 [ %sum, %latch ]
  ret i64 %result
}

; Commuted operands (invariant term as arg 0, accumulator as arg 1) also fold.
; CHECK-LABEL: define i64 @checked_sum_commuted(
; CHECK:       checked.sum.loop:
; CHECK:       checked.sum.fast:
; O2-LABEL:    define i64 @checked_sum_commuted(
; O2:          mul nsw i128
; O2:          br i1 {{.*}}, label %checked.sum.fast, label %loop
; O2:          checked.sum.fast:
define i64 @checked_sum_commuted(i64 %seed, i64 %term) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %total = phi i64 [ %seed, %entry ], [ %sum, %latch ]
  %add = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %term, i64 %total)
  %sum = extractvalue { i64, i1 } %add, 0
  %ov = extractvalue { i64, i1 } %add, 1
  br i1 %ov, label %trap, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop

trap:
  call void @overflow_trap()
  unreachable

exit:
  %result = phi i64 [ %sum, %latch ]
  ret i64 %result
}

; Loop-varying increment must NOT be folded.
; CHECK-LABEL: define i64 @checked_sum_varying(
; CHECK-NOT:   checked.sum.fast:
; O2-LABEL:    define i64 @checked_sum_varying(
; O2-NOT:      checked.sum.fast:
define i64 @checked_sum_varying(i64 %seed) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %total = phi i64 [ %seed, %entry ], [ %sum, %latch ]
  %add = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %total, i64 %i)
  %sum = extractvalue { i64, i1 } %add, 0
  %ov = extractvalue { i64, i1 } %add, 1
  br i1 %ov, label %trap, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop

trap:
  call void @overflow_trap()
  unreachable

exit:
  %result = phi i64 [ %sum, %latch ]
  ret i64 %result
}

; Loop with signed division whose divisor can hit zero must NOT be folded.
; CHECK-LABEL: define i64 @checked_sum_sdiv(
; CHECK-NOT:   checked.sum.fast:
; O2-LABEL:    define i64 @checked_sum_sdiv(
; O2-NOT:      checked.sum.fast:
define i64 @checked_sum_sdiv(i64 %seed, i64 %term) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %total = phi i64 [ %seed, %entry ], [ %sum2, %latch ]
  %div = sub i64 17, %i
  %q = sdiv i64 42, %div
  %add1 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %total, i64 %term)
  %sum1 = extractvalue { i64, i1 } %add1, 0
  %ov1 = extractvalue { i64, i1 } %add1, 1
  br i1 %ov1, label %trap, label %step2

step2:
  %add2 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %sum1, i64 %q)
  %sum2 = extractvalue { i64, i1 } %add2, 0
  %ov2 = extractvalue { i64, i1 } %add2, 1
  br i1 %ov2, label %trap, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop

trap:
  call void @overflow_trap()
  unreachable

exit:
  %result = phi i64 [ %sum2, %latch ]
  ret i64 %result
}

; Loop with dynamic alloca must NOT be folded.
; CHECK-LABEL: define i64 @checked_sum_alloca(
; CHECK-NOT:   checked.sum.fast:
; O2-LABEL:    define i64 @checked_sum_alloca(
; O2-NOT:      checked.sum.fast:
define i64 @checked_sum_alloca(i64 %seed, i64 %term, ptr %sink) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %total = phi i64 [ %seed, %entry ], [ %sum, %latch ]
  %tmp = alloca i64, i64 %i
  store volatile ptr %tmp, ptr %sink
  %add = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %total, i64 %term)
  %sum = extractvalue { i64, i1 } %add, 0
  %ov = extractvalue { i64, i1 } %add, 1
  br i1 %ov, label %trap, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop

trap:
  call void @overflow_trap()
  unreachable

exit:
  %result = phi i64 [ %sum, %latch ]
  ret i64 %result
}

; Array<T> backing read peels 1 iteration both standalone (intrinsic form) and
; inside default<O2> (after CJGCInstrReplace turns it into !GC_Read_Ref_IID load).
; CHECK-LABEL: define void @array_view_peel_intrinsic(
; CHECK:       loop.peel:
; CHECK:       loop:
; O2-LABEL:    define void @array_view_peel_intrinsic(
; O2:          loop.peel:
; O2:          @llvm.cj.gcread.ref
; O2:          loop:
define void @array_view_peel_intrinsic(ptr dereferenceable(24) %arr, i64 %row, i64 %n) gc "cangjie" !cj.param.layouts !99 {
entry:
  %cmp0 = icmp sgt i64 %n, 0
  br i1 %cmp0, label %preheader, label %exit

preheader:
  %backing = load ptr addrspace(1), ptr %arr, align 8
  %len.ptr = getelementptr inbounds %"record.std.core:Array<T>", ptr %arr, i32 0, i32 2
  %len = load i64, ptr %len.ptr, align 8
  br label %loop

loop:
  %i = phi i64 [ 0, %preheader ], [ %next, %body ]
  %inbounds = icmp ult i64 %row, %len
  br i1 %inbounds, label %body, label %oob

body:
  %slot = getelementptr inbounds %"ArrayLayout.std.core:Array<T>", ptr addrspace(1) %backing, i64 0, i32 1, i64 %row
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %backing, ptr addrspace(1) %slot)
  call void @use_ref(ptr addrspace(1) %ref, i64 %i)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop

oob:
  call void @bounds_trap()
  unreachable

exit:
  ret void
}

; Short counted Array<T> loop (< 7 iterations) must NOT be peeled.
; CHECK-LABEL: define void @array_view_short_loop_no_peel(
; CHECK-NOT:   loop.peel:
; O2-LABEL:    define void @array_view_short_loop_no_peel(
; O2-NOT:      body.peel:
define void @array_view_short_loop_no_peel(ptr dereferenceable(24) %arr, i64 %row) gc "cangjie" !cj.param.layouts !99 {
entry:
  %backing = load ptr addrspace(1), ptr %arr, align 8
  %len.ptr = getelementptr inbounds %"record.std.core:Array<T>", ptr %arr, i32 0, i32 2
  %len = load i64, ptr %len.ptr, align 8
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %inbounds = icmp ult i64 %row, %len
  br i1 %inbounds, label %body, label %oob

body:
  %slot = getelementptr inbounds %"ArrayLayout.std.core:Array<T>", ptr addrspace(1) %backing, i64 0, i32 1, i64 %row
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %backing, ptr addrspace(1) %slot)
  call void @use_ref(ptr addrspace(1) %ref, i64 %i)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 3
  br i1 %done, label %exit, label %loop

oob:
  call void @bounds_trap()
  unreachable

exit:
  ret void
}

!99 = !{i32 0, %"record.std.core:Array<T>" undef}
