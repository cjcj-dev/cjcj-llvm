; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -unroll-allow-partial -S %s | FileCheck %s --check-prefix=COPY
; RUN: sed 's/%next, %limit/%next, %n/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=COPY
; RUN: sed 's/1024/128/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=COPY

; A varying inner trip count produces different latch arithmetic in each
; copy. An invariant inner count or an explicit request still permits copies.
; CHECK-LABEL: @nested(
; CHECK: store i64
; CHECK-NOT: store i64
; CHECK: ret void
; COPY-LABEL: @nested(
; COPY: store i64
; COPY: store i64
define void @nested(ptr addrspace(1) %a, i64 %n) gc "cangjie" {
entry:
  br label %outer

outer:
  %limit = phi i64 [ 1024, %entry ], [ %dec, %outer.latch ]
  br label %inner

inner:
  %i = phi i64 [ 0, %outer ], [ %next, %latch ]
  %slot = getelementptr i64, ptr addrspace(1) %a, i64 %i
  %v = load i64, ptr addrspace(1) %slot
  %set = icmp slt i64 %v, %i
  br i1 %set, label %write, label %latch

write:
  store i64 %i, ptr addrspace(1) %slot
  br label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %limit
  br i1 %done, label %outer.latch, label %inner

outer.latch:
  %dec = add nsw i64 %limit, -1
  %end = icmp eq i64 %dec, 0
  br i1 %end, label %exit, label %outer

exit:
  ret void
}
