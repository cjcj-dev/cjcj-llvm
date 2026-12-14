; RUN: opt --cangjie-pipeline -passes=place-safepoints -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=place-safepoints -spp-all-backedges -S %s | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -passes=place-safepoints -spp-counted-loop-trip-width=9 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/add i64 %i, 1/add i64 %i, 2/' %s | opt --cangjie-pipeline -passes=place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/icmp eq i64/icmp ne i64/' %s | opt --cangjie-pipeline -passes=place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -passes=place-safepoints,cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=GC

; A zero limit denotes a full wrap. RawDist = Limit - (Start + 1) = -1,
; so the first chunk still stops at 1024. A match exits at the original IV.
; Short scans (<= 1024) exit directly from strip.poll with zero polls.
; CHECK-LABEL: @find(
; CHECK: %strip.limit = freeze i64 %n
; CHECK: strip.chunk:
; CHECK: %strip.start = phi i64 [ 0, %entry ], [ %inc, %strip.poll.backedge ]
; CHECK: %strip.first = add i64 %strip.start, 1
; CHECK: %strip.dist = sub i64 %strip.limit, %strip.first
; CHECK: %strip.step = call i64 @llvm.umin.i64(i64 %strip.dist, i64 1023)
; CHECK: %strip.stop = add i64 %strip.first, %strip.step
; CHECK: loop:
; CHECK: %i = phi i64 [ %strip.start, %strip.chunk ], [ %inc, %latch ]
; CHECK: br i1 %found, label %exit, label %latch
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: %strip.done = icmp eq i64 %inc, %strip.stop
; CHECK: strip.poll:
; CHECK-NEXT: %done = icmp eq i64 %inc, %strip.limit
; CHECK-NEXT: br i1 %done, label %exit, label %strip.poll.backedge
; CHECK: strip.poll.backedge:
; CHECK-NEXT: call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT: br label %strip.chunk
; CHECK: %result = phi i64 [ %i, %loop ], [ %inc, %strip.poll ]
; KEEP-LABEL: @find(
; KEEP-NOT: strip.chunk
; KEEP: latch:
; KEEP: @CJ_MCC_HandleSafepoint
; GC-LABEL: @find(
; GC: strip.chunk:
; GC: [[ARRAY:%.*]] = phi ptr addrspace(1)
; GC: loop:
; GC: getelementptr inbounds ptr, ptr addrspace(1) [[ARRAY]]
; GC-NOT: @llvm.cj.gc.statepoint
; GC: strip.poll.backedge:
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
