; RUN: opt -passes=cj-wasm-roots,verify -S %s | FileCheck %s
; RUN: sed 's/\[ %a, %left \], \[ %b, %right \]/[ %fallback, %left ], [ %b, %right ]/' %s > %t
; RUN: not opt -passes=cj-wasm-roots -disable-output %t 2>&1 | FileCheck %s --check-prefix=WRONG

target triple = "wasm32-unknown-wasi"
target datalayout = "e-p:32:32-p1:32:32"

declare ptr addrspace(1) @get()
declare void @use(ptr addrspace(1), ptr addrspace(1))

; insertAfter sinks the barrier and its two operands into the join.
; Neither predecessor-local allocation can be named at the barrier.
define void @sink(i1 %c, ptr addrspace(1) %fallback) gc "cangjie" {
  br i1 %c, label %left, label %right
left:
  %a = call ptr addrspace(1) @get()
  %x = getelementptr i8, ptr addrspace(1) %a, i32 20
  br label %join
right:
  %b = call ptr addrspace(1) @get()
  %y = getelementptr inbounds i8, ptr addrspace(1) %b, i32 8
  br label %join
join:
  %field = phi ptr addrspace(1) [ %y, %right ], [ %x, %left ]
  %owner = phi ptr addrspace(1) [ %a, %left ], [ %b, %right ]
  call void @use(ptr addrspace(1) %owner, ptr addrspace(1) %field)
  ret void
}
; CHECK-LABEL: define void @sink(
; CHECK: join:
; CHECK: store ptr addrspace(1) %owner,
; CHECK: call void @use(
; WRONG: merged derived reference field has a non-inbounds or inttoptr incoming whose base is not live
