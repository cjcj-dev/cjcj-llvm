; RUN: opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S %s | FileCheck %s --check-prefix=RARE
; RUN: sed 's/i32 2000/i32 1/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/declare void @observe()/declare void @observe() returns_twice/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: opt -passes='cgscc(inline)' -inline-threshold=15 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^define i32 @caller/s/ gc "cangjie"//' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^define i32 @get/s/ gc "cangjie"//' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^  br i1/s/, !prof !0//' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=RARE
; RUN: sed '/^  br i1/s/label %exception/label %forward/; /^exception:/i forward:\n  br label %exception' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^  br i1/s/label %ok/label %other/; /^ok:/i other:\n  %hot = icmp eq i32 %v, 42\n  br i1 %hot, label %ok, label %exception, !prof !0' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^  br i1/c\  switch i32 %v, label %ok [i32 0, label %exception], !prof !1' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S | FileCheck %s --check-prefix=RARE
; RUN: sed '/^  store volatile/p; s/i32 2000/i32 1/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -inline-cost-full -pass-remarks-missed=inline -disable-output 2> %t.cost
; RUN: sed '/^  store volatile/p' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -inline-cost-full -pass-remarks-missed=inline -disable-output 2>> %t.cost
; RUN: FileCheck %s --check-prefix=CAP < %t.cost
; Forty chargeable stores saturate the per-inline credit of 20 * InstrCost.
; CAP: 'get' not inlined into 'caller' {{.*}}(cost=[[#HOT:]], threshold=
; CAP: 'get' not inlined into 'caller' {{.*}}(cost=[[#HOT-100]], threshold=
;
; Same callee and hot path in each arm. The no-return exception block must
; still be visited for legality, even when its contribution to cost is small.
declare void @observe()
declare void @rt$CreateOverflowException_msg.cold.test() cold noreturn
@where = external global i32

define i32 @get(i32 %v) gc "cangjie" {
entry:
  %invalid = icmp slt i32 %v, 0
  br i1 %invalid, label %exception, label %ok, !prof !0
ok:
  ret i32 %v
exception:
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
!1 = !{!"branch_weights", i32 2000, i32 1}
