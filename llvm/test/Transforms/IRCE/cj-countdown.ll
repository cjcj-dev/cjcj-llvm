; RUN: opt --cangjie-pipeline -passes='irce,simplifycfg' -verify-each -S %s | FileCheck %s
; RUN: sed 's/sgt i64 %j, 1/sge i64 %j, 0/' %s | opt --cangjie-pipeline -passes='irce,simplifycfg' -verify-each -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%limit, -2/%limit, -1/' %s | opt --cangjie-pipeline -passes='irce,simplifycfg' -verify-each -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%limit, 1/%limit, -1/' %s | opt --cangjie-pipeline -passes='irce,simplifycfg' -verify-each -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; ALIAS //;s/ult i64 %j, %limit/ult i64 %j, %bound/' %s | opt --cangjie-pipeline -passes='irce,simplifycfg' -verify-each -S | FileCheck %s --check-prefix=KEEP
;
; An inner search starts at the outer index and counts down. A backedge
; taken at zero, a start equal to limit, or a zero-trip-count wrap in the
; outer loop must retain the potentially trapping check. A bound loaded
; from the same array can change on every iteration.
; CHECK-LABEL: define void @search(
; CHECK-NOT: call void @fail
; CHECK: ret void
; KEEP-LABEL: define void @search(
; KEEP: call void @fail
define void @search(i64 %limit, ptr addrspace(1) %data, i64 %key) gc "cangjie" {
entry:
  %enter = icmp sgt i64 %limit, 1
  %last = add i64 %limit, -2
  br i1 %enter, label %outer, label %exit

outer:
  %i = phi i64 [ 1, %entry ], [ %next, %latch ]
  %k = phi i64 [ 0, %entry ], [ %inc, %latch ]
  br label %inner

inner:
  %j = phi i64 [ %i, %outer ], [ %dec, %store ]
  %dec = add i64 %j, -1
  %src = getelementptr i64, ptr addrspace(1) %data, i64 %dec
  %value = load i64, ptr addrspace(1) %src
  %move = icmp sgt i64 %value, %key
  br i1 %move, label %check, label %latch

check:
  ; ALIAS %bound = load i64, ptr addrspace(1) %data
  %ok = icmp ult i64 %j, %limit
  br i1 %ok, label %store, label %trap

trap:
  call void @fail()
  unreachable

store:
  %dst = getelementptr i64, ptr addrspace(1) %data, i64 %j
  store i64 %value, ptr addrspace(1) %dst
  %again = icmp sgt i64 %j, 1
  br i1 %again, label %inner, label %latch

latch:
  %next = add i64 %i, 1
  %inc = add i64 %k, 1
  %done = icmp eq i64 %k, %last
  br i1 %done, label %exit, label %outer

exit:
  ret void
}
declare void @fail()
