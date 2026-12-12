; RUN: opt --cangjie-pipeline -passes=irce -verify-each -S %s | FileCheck %s
; RUN: sed 's/, !GC_Read_Ref_IID !0//' %s | opt --cangjie-pipeline -passes=irce -verify-each -S | FileCheck %s --check-prefix=PLAIN
;
; Cloning this outer loop to remove a single range check would duplicate
; the entire inner barrier loop. Plain loads retain normal IRCE behavior.
; CHECK-LABEL: @nested(
; CHECK: br i1 %ok,
; CHECK: !GC_Read_Ref_IID
; CHECK-NOT: .postloop
; CHECK-NOT: !GC_Read_Ref_IID
; PLAIN-LABEL: @nested(
; PLAIN: br i1 true,
; PLAIN: inner.postloop:
define void @nested(ptr addrspace(1) %src, ptr %out, i32 %n, i32 %length) gc "cangjie" {
entry:
  %enter = icmp sgt i32 %n, 0
  br i1 %enter, label %outer, label %exit

outer:
  %i = phi i32 [ 0, %entry ], [ %next, %latch ]
  %next = add nuw nsw i32 %i, 1
  %ok = icmp ult i32 %i, %length
  br i1 %ok, label %inner, label %fail, !prof !1

inner:
  %j = phi i32 [ 0, %outer ], [ %inc, %inner ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %src, i32 %j
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot, !GC_Read_Ref_IID !0
  store ptr addrspace(1) %ref, ptr %out
  %inc = add i32 %j, 1
  %done = icmp eq i32 %inc, 128
  br i1 %done, label %latch, label %inner

latch:
  %more = icmp slt i32 %next, %n
  br i1 %more, label %outer, label %exit

fail:
  call void @trap()
  unreachable

exit:
  ret void
}
declare void @trap()
!0 = !{}
!1 = !{!"branch_weights", i32 64, i32 1}
