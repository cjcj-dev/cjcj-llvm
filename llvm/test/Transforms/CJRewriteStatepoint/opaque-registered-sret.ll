; RUN: opt --opaque-pointers -passes=cj-rewrite-statepoint -cj-spp-reject-unregistered-sret-arg -verify-each -S %s | FileCheck %s

%S = type { ptr addrspace(1), i64 }
declare void @fill(ptr noalias sret(%S)) "gc-leaf-function"
declare void @poll()

; Exercise the registration check independently of struct liveness analysis.
; CHECK-LABEL: define void @local(
; CHECK: call void @fill(ptr sret(%S) %slot)
define void @local() gc "cangjie" {
  %slot = alloca %S
  call void @fill(ptr sret(%S) %slot)
  ret void
}
; CHECK-LABEL: define void @forward(
; CHECK: call void @fill(ptr sret(%S) %slot)
define void @forward(ptr noalias sret(%S) %slot) gc "cangjie" {
  call void @fill(ptr sret(%S) %slot)
  ret void
}
; CHECK-LABEL: define void @safepoint(
; CHECK: call token {{.*}}@llvm.cj.gc.statepoint{{.*}}@poll
define void @safepoint() gc "cangjie" {
  call void @poll()
  ret void
}

; CHECK-LABEL: define void @indirect(
; CHECK: @llvm.cj.gc.statepoint{{.*}}ptr elementtype(void (i32)) %fn
define void @indirect(ptr %fn) gc "cangjie" {
  call void %fn(i32 7)
  ret void
}
