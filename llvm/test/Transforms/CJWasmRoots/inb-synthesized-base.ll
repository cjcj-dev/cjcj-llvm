; RUN: opt -passes=cj-wasm-roots,verify -S %s | FileCheck %s

target datalayout = "e:m:e-p:32:32-p1:32:32-i64:64-n32:64-S128-ni:1"
target triple = "wasm32-unknown-wasi"

declare i8 addrspace(1)* @get()
declare void @collect()
declare void @use(i8 addrspace(1)*)

; The optimizer can merge field addresses without leaving a parallel base PHI.
; Both bases are object starts available on their incoming edges. Materialize
; and publish the corresponding base PHI before publishing the derived PHI.
define void @synthesized_base(i1 %c, i32 %n) {
entry:
  br i1 %c, label %left, label %right
left:
  %a = call i8 addrspace(1)* @get()
  %x = getelementptr i8, i8 addrspace(1)* %a, i32 %n
  br label %join
right:
  %b = call i8 addrspace(1)* @get()
  %y = getelementptr inbounds i8, i8 addrspace(1)* %b, i32 8
  br label %join
join:
  %p = phi i8 addrspace(1)* [ %x, %left ], [ %y, %right ]
  call void @collect()
  call void @use(i8 addrspace(1)* %p)
  ret void
}

; CHECK-LABEL: define void @synthesized_base(
; CHECK: join:
; CHECK: %p.base = phi i8 addrspace(1)* [ %a, %left ], [ %b, %right ]
; CHECK: store i8 addrspace(1)* %p.base{{[0-9]*}},
; CHECK: call void @collect()
