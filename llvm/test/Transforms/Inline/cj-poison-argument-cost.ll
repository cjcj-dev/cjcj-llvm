; RUN: opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=5 -S %s | FileCheck %s
; RUN: opt -passes='cgscc(inline)' -inline-threshold=5 -S %s | FileCheck %s --check-prefix=KEEP

; The nested call only materializes the value. The live-argument variant
; must still pay for both pointer operands.
declare void @consume(ptr, i64, ptr)

define void @unused(i64 %v) gc "cangjie" {
  call void @consume(ptr poison, i64 %v, ptr poison)
  ret void
}

define void @live(i64 %v) gc "cangjie" {
  call void @consume(ptr @a, i64 %v, ptr @b)
  ret void
}

@a = external global i64
@b = external global i64

; CHECK-LABEL: define void @caller(
; CHECK: call void @consume(ptr poison, i64 %v, ptr poison)
; CHECK: call void @live(i64 %v)
; KEEP-LABEL: define void @caller(
; KEEP: call void @unused(i64 %v)
; KEEP: call void @live(i64 %v)
define void @caller(i64 %v) gc "cangjie" {
  call void @unused(i64 %v)
  call void @live(i64 %v)
  ret void
}
