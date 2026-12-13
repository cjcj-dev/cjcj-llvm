; RUN: opt -passes='loop(loop-idiom),verify' -S %s | FileCheck %s
; RUN: sed 's/store i32 42/store volatile i32 42/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/store i32 42/store i32 %k/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/ptr %%p$/ptr %%table/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"

; All row pointers come from an immutable local table. The outer induction
; has no effect on the stores or the path to them.
define void @repeat(ptr %row) gc "cangjie" {
; CHECK-LABEL: define void @repeat(
; CHECK: store i32 42, ptr %p
; CHECK: icmp eq i32 %next, 1
; KEEP: icmp eq i32 %next, 80
entry:
  %table = alloca ptr
  store ptr %row, ptr %table
  br label %outer
outer:
  %k = phi i32 [ 0, %entry ], [ %next, %latch ]
  %base = load ptr, ptr %table
  br label %inner
inner:
  %i = phi i32 [ 0, %outer ], [ %inc, %inner ]
  %p = getelementptr i32, ptr %base, i32 %i
  store i32 42, ptr %p
  %inc = add i32 %i, 1
  %last = icmp eq i32 %inc, 128
  br i1 %last, label %latch, label %inner
latch:
  %next = add i32 %k, 1
  %done = icmp eq i32 %next, 80
  br i1 %done, label %exit, label %outer
exit:
  ret void
}
