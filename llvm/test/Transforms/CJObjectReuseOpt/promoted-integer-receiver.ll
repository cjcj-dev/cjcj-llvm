; RUN: opt --cangjie-pipeline -passes=cj-object-reuse-opt -S %s | FileCheck %s

%TypeInfo = type { i8*, i8, i8, i16, i32 }
@info = global %TypeInfo { i8* null, i8 22, i8 65, i16 3, i32 8 } #0

declare void @"promoted<init>"(i64, %TypeInfo*) nounwind readonly

; The promoted operand is an integer even though it comes from an alloca.
; CHECK-LABEL: define void @promoted_receiver(
; CHECK: call void @"promoted<init>"(i64 %a, %TypeInfo* @info)
; CHECK: call void @"promoted<init>"(i64 %b, %TypeInfo* @info)
define void @promoted_receiver() {
  %first = alloca i64
  %a = ptrtoint i64* %first to i64
  call void @"promoted<init>"(i64 %a, %TypeInfo* @info)
  %second = alloca i64
  %b = ptrtoint i64* %second to i64
  call void @"promoted<init>"(i64 %b, %TypeInfo* @info)
  ret void
}

attributes #0 = { "NotModifiableClass" }
