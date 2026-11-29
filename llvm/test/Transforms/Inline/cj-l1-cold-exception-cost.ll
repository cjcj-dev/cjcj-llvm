; RUN: opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S %s | FileCheck %s --check-prefix=RARE
; RUN: sed 's/i32 2000/i32 1/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/declare void @observe()/declare void @observe() returns_twice/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: opt -passes='cgscc(inline)' -inline-threshold=15 -S %s | FileCheck %s --check-prefix=KEEP
;
; Same callee and hot path in each arm. The no-return exception block must
; still be visited for legality, even when its contribution to cost is small.
declare void @observe()
declare void @rt$CreateOverflowException_msg.cold.test() cold noreturn
@where = external global i32

define i32 @get(i32 %v) gc "cangjie" {
entry:
  %invalid = icmp slt i32 %v, 0
  br i1 %invalid, label %throw, label %ok, !prof !0
ok:
  ret i32 %v
throw:
  call void @observe()
  store volatile i32 0, i32* @where
  store volatile i32 1, i32* @where
  store volatile i32 2, i32* @where
  store volatile i32 3, i32* @where
  store volatile i32 4, i32* @where
  store volatile i32 5, i32* @where
  store volatile i32 6, i32* @where
  store volatile i32 7, i32* @where
  store volatile i32 8, i32* @where
  store volatile i32 9, i32* @where
  store volatile i32 10, i32* @where
  store volatile i32 11, i32* @where
  store volatile i32 12, i32* @where
  store volatile i32 13, i32* @where
  store volatile i32 14, i32* @where
  store volatile i32 15, i32* @where
  store volatile i32 16, i32* @where
  store volatile i32 17, i32* @where
  store volatile i32 18, i32* @where
  store volatile i32 19, i32* @where
  call void @rt$CreateOverflowException_msg.cold.test()
  unreachable
}

; RARE-LABEL: @caller(
; RARE-NOT: call i32 @get(
; RARE: call void @"rt$CreateOverflowException_msg.cold.test"
; KEEP-LABEL: @caller(
; KEEP: call i32 @get(
define i32 @caller(i32 %x) gc "cangjie" {
  %r = call i32 @get(i32 %x)
  ret i32 %r
}
!0 = !{!"branch_weights", i32 1, i32 2000}
