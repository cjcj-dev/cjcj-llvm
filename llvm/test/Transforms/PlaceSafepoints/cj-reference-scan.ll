; RUN: opt --cangjie-pipeline -passes=place-safepoints -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=place-safepoints -spp-all-backedges -S %s | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -passes=place-safepoints -spp-counted-loop-trip-width=9 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/add i64 %i, 1/add i64 %i, 2/' %s | opt --cangjie-pipeline -passes=place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/icmp eq i64/icmp ne i64/' %s | opt --cangjie-pipeline -passes=place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=GC

; A zero limit denotes a full wrap. The inclusive last index is then -1,
; so the first chunk still stops at 1024. A match exits at the original IV.
; CHECK-LABEL: @find(
; CHECK: %scan.limit = freeze i64 %n
; CHECK: scan.chunk:
; CHECK: %scan.start = phi i64 [ 0, %entry ], [ %inc, %scan.poll ]
; CHECK: [[LAST:%.*]] = sub i64 %scan.limit, 1
; CHECK: [[END:%.*]] = or i64 %scan.start, 1023
; CHECK: [[MIN:%.*]] = call i64 @llvm.umin.i64(i64 [[LAST]], i64 [[END]])
; CHECK: %scan.stop = add i64 [[MIN]], 1
; CHECK: loop:
; CHECK: %i = phi i64 [ %scan.start, %scan.chunk ], [ %inc, %latch ]
; CHECK: br i1 %found, label %exit, label %latch
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: icmp eq i64 %inc, %scan.stop
; CHECK: scan.poll:
; CHECK: icmp eq i64 %inc, %scan.limit
; CHECK: @CJ_MCC_HandleSafepoint
; CHECK: br i1 %done, label %exit, label %scan.chunk
; CHECK: %result = phi i64 [ %i, %loop ], [ %inc, %scan.poll ]
; KEEP-LABEL: @find(
; KEEP-NOT: scan.chunk
; KEEP: latch:
; KEEP: @CJ_MCC_HandleSafepoint
; GC-LABEL: @find(
; GC: scan.chunk:
; GC: [[ARRAY:%.*]] = phi ptr addrspace(1)
; GC: loop:
; GC: getelementptr inbounds ptr, ptr addrspace(1) [[ARRAY]]
; GC-NOT: @llvm.cj.gc.statepoint
; GC: scan.poll:
; GC: @llvm.cj.gc.statepoint
; GC: @llvm.cj.gc.relocate
define i64 @find(ptr addrspace(1) %array, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %slot = getelementptr inbounds ptr, ptr addrspace(1) %array, i64 %i
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %array, ptr addrspace(1) %slot)
  %found = icmp eq ptr addrspace(1) %ref, null
  br i1 %found, label %exit, label %latch
latch:
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, %n
  br i1 %done, label %exit, label %loop
exit:
  %result = phi i64 [ %i, %loop ], [ %inc, %latch ]
  ret i64 %result
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
