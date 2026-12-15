; RUN: opt -passes=cj-simple-range-analysis -verify-each -S %s | FileCheck %s
; RUN: opt -passes=cj-simple-range-analysis,cj-simple-range-analysis -verify-each -S %s | FileCheck %s --check-prefix=IDEMPOTENT

declare void @throw_oob(i64, i64) noreturn

; 1. POSITIVE (fasta generateRandom shape): 0-based counted loop with
;    icmp eq %i, %len -> unreachable throw. Versions with overflow-safe
;    guard (%n - 1) <u %len; fast path removes the throw edge completely,
;    slow path preserves exact throw and side effects.
; CHECK-LABEL: @version_generate_random(
; CHECK: preheader:
; CHECK: %bc.llimit = freeze i64 %n
; CHECK: %bc.len = freeze i64 %len
; CHECK: %bc.trips = sub i64 %bc.llimit, 0
; CHECK: %bc.last = sub i64 %bc.trips, 1
; CHECK: %bc.ok = icmp ult i64 %bc.last, %bc.len
; CHECK: br i1 %bc.ok, label %loop.bc.slow.ph.bc.fast, label %loop.bc.slow.ph
; CHECK: loop.bc.fast:
; CHECK-NOT: br i1 {{.*}}, label %throw
; CHECK: br label %body.bc.fast
; CHECK: loop:
; CHECK: br i1 %oob, label %throw, label %body
; CHECK: exit:
; CHECK: phi i32
;
; IDEMPOTENT-LABEL: @version_generate_random(
; IDEMPOTENT-COUNT-1: %bc.ok = icmp ult
define i32 @version_generate_random(ptr %buf, i64 %n, i64 %len, i32 %seed) gc "cangjie" {
entry:
  %pos = icmp sgt i64 %n, 0
  br i1 %pos, label %preheader, label %ret0

preheader:
  br label %loop

loop:
  %i = phi i64 [ 0, %preheader ], [ %i.next, %body ]
  %s = phi i32 [ %seed, %preheader ], [ %s.next, %body ]
  %mul = mul i32 %s, 3877
  %add = add i32 %mul, 29573
  %s.next = urem i32 %add, 139968
  %oob = icmp eq i64 %i, %len
  br i1 %oob, label %throw, label %body

throw:
  call void @throw_oob(i64 %len, i64 %i)
  unreachable

body:
  %gep = getelementptr i32, ptr %buf, i64 %i
  store i32 %s.next, ptr %gep, align 4
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i32 %s.next

ret0:
  ret i32 %seed
}

; 2. POSITIVE (fasta generateDna 2-level shape): non-zero-init IVs %i and %o
;    plus inner 0-based loop %y < %keys_len checking %y == %probs_len.
;    Emits uadd.with.overflow guards for %i and %o plus ult guard for %y,
;    and folds ALL THREE bounds checks in the fast-path clone.
; CHECK-LABEL: @version_generate_dna_2level(
; CHECK: preheader:
; CHECK: call { i64, i1 } @llvm.uadd.with.overflow.i64
; CHECK: %bc.all.ok{{[0-9]*}} = and i1
; CHECK: br i1 %bc.all.ok{{[0-9]*}}, label %mid.bc.slow.ph.bc.fast, label %mid.bc.slow.ph
; CHECK: mid.bc.fast:
; CHECK-NOT: label %throw.rb
; CHECK-NOT: label %throw.probs
; CHECK-NOT: label %throw.wb
; CHECK: mid:
; CHECK: br i1 %in.rb, label %mid.body, label %throw.rb
; CHECK: inner:
; CHECK: br i1 %oob.probs, label %throw.probs, label %inner.body
; CHECK: hit:
; CHECK: br i1 %in.wb, label %hit.store, label %throw.wb
define i64 @version_generate_dna_2level(ptr %rb, i64 %rb_len, ptr %wb, i64 %wb_len, ptr %probs, i64 %probs_len, i64 %keys_len, i64 %i0, i64 %o0, i64 %o_end) gc "cangjie" {
entry:
  br label %preheader

preheader:
  br label %mid

mid:
  %i = phi i64 [ %i0, %preheader ], [ %i.next, %mid.latch ]
  %o = phi i64 [ %o0, %preheader ], [ %o.next, %mid.latch ]
  %in.rb = icmp ult i64 %i, %rb_len
  br i1 %in.rb, label %mid.body, label %throw.rb

throw.rb:
  call void @throw_oob(i64 %rb_len, i64 %i)
  unreachable

mid.body:
  %pr = getelementptr double, ptr %rb, i64 %i
  %r = load double, ptr %pr, align 8
  %has_k = icmp sgt i64 %keys_len, 0
  br i1 %has_k, label %inner, label %mid.latch

inner:
  %y = phi i64 [ 0, %mid.body ], [ %y.next, %inner.latch ]
  %oob.probs = icmp eq i64 %y, %probs_len
  br i1 %oob.probs, label %throw.probs, label %inner.body

throw.probs:
  call void @throw_oob(i64 %probs_len, i64 %y)
  unreachable

inner.body:
  %pp = getelementptr double, ptr %probs, i64 %y
  %pv = load double, ptr %pp, align 8
  %lt = fcmp olt double %r, %pv
  br i1 %lt, label %hit, label %inner.latch

hit:
  %in.wb = icmp ult i64 %o, %wb_len
  br i1 %in.wb, label %hit.store, label %throw.wb

throw.wb:
  call void @throw_oob(i64 %wb_len, i64 %o)
  unreachable

hit.store:
  %pw = getelementptr i8, ptr %wb, i64 %o
  store i8 65, ptr %pw, align 1
  br label %mid.latch

inner.latch:
  %y.next = add nuw nsw i64 %y, 1
  %y.done = icmp eq i64 %y.next, %keys_len
  br i1 %y.done, label %mid.latch, label %inner

mid.latch:
  %i.next = add i64 %i, 1
  %o.next = add i64 %o, 1
  %mid.done = icmp eq i64 %o.next, %o_end
  br i1 %mid.done, label %exit, label %mid

exit:
  ret i64 %o.next
}

; 3. NEGATIVE: optsize function MUST NOT version (prevents code size bloat).
; CHECK-LABEL: @no_version_optsize(
; CHECK-NOT: bc.fast
; CHECK: br i1 %oob, label %throw, label %body
define void @no_version_optsize(ptr %buf, i64 %n, i64 %len) optsize gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %body ]
  %oob = icmp eq i64 %i, %len
  br i1 %oob, label %throw, label %body

throw:
  call void @throw_oob(i64 %len, i64 %i)
  unreachable

body:
  %gep = getelementptr i64, ptr %buf, i64 %i
  store i64 %i, ptr %gep, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; 4. NEGATIVE: Non-unreachable exit (normal early return) MUST NOT version.
; CHECK-LABEL: @no_version_normal_early_exit(
; CHECK-NOT: bc.fast
; CHECK: br i1 %early, label %early_ret, label %body
define i64 @no_version_normal_early_exit(ptr %buf, i64 %n, i64 %len) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %body ]
  %early = icmp eq i64 %i, %len
  br i1 %early, label %early_ret, label %body

early_ret:
  ret i64 %i

body:
  %gep = getelementptr i64, ptr %buf, i64 %i
  store i64 %i, ptr %gep, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %n
}
