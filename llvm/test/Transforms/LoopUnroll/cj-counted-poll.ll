; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -partial-unrolling-threshold=8 -passes=loop-unroll -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -unroll-partial-threshold=8 -passes=loop-unroll -S %s | FileCheck %s --check-prefix=SMALL

; CHECK-LABEL: @vector_loop(
; CHECK: store <16 x i8>
; CHECK: store <16 x i8>
; SMALL-LABEL: @vector_loop(
; SMALL: store <16 x i8>
; SMALL-NOT: store <16 x i8>
; SMALL: ret void
define void @vector_loop(ptr %p, <16 x i8> %mask) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %slot = getelementptr i8, ptr %p, i64 %i
  %v = load <16 x i8>, ptr %slot, align 1
  %masked = xor <16 x i8> %v, %mask
  store <16 x i8> %masked, ptr %slot, align 1
  %next = add nuw i64 %i, 16
  %done = icmp eq i64 %next, 16000000
  br i1 %done, label %exit, label %loop, !llvm.loop !0
exit:
  ret void
}

!0 = distinct !{!0, !1}
!1 = !{!"llvm.loop.isvectorized", i32 1}
