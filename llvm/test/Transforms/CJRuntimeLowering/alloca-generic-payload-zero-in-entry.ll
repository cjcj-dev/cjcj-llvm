; RUN: opt -passes=cj-runtime-lowering,verify -S %s | FileCheck %s

%Payload = type { i8 addrspace(1)* }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i32*, i8*, i8*, i8*, i8*, i8*, i8* }
@box.ti = external global %TypeInfo, !RelatedType !0 #0
@layout = external global %Payload
!0 = !{%Payload undef}

; CHECK-LABEL: define void @loop_box(
; CHECK: entry:
; CHECK: %[[BOX:.*]] = alloca { %TypeInfo*, %Payload }
; CHECK: store i8* bitcast (%TypeInfo* @box.ti to i8*)
; CHECK: %[[BYTES:.*]] = bitcast { %TypeInfo*, %Payload }* %[[BOX]] to i8*
; CHECK-NEXT: %[[DATA:.*]] = getelementptr i8, i8* %[[BYTES]], i32 8
; CHECK-NEXT: call void @llvm.memset{{.*}}%[[DATA]], i8 0, i64 8
; CHECK: call void @testattr()
; CHECK: loop:
; CHECK: call void @llvm.memset{{.*}}%[[DATA]], i8 0, i64 8
; CHECK: call void @fill(
define void @loop_box(i1 %again) gc "cangjie" {
entry:
  call void @testattr()
  br label %loop
loop:
  %box = call i8 addrspace(1)* @llvm.cj.alloca.generic(i8* bitcast (%TypeInfo* @box.ti to i8*), i32 8)
  call void @fill(i8 addrspace(1)* noalias sret(i8) %box)
  br i1 %again, label %loop, label %exit
exit:
  ret void
}

declare i8 addrspace(1)* @llvm.cj.alloca.generic(i8*, i32)
declare void @fill(i8 addrspace(1)* noalias sret(i8))
declare void @testattr()

attributes #0 = { "NotModifiableClass" }
