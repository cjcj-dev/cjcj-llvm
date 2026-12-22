; RUN: opt < %s -passes=deadargelim -S | FileCheck %s

; !cj.param.layouts is keyed by argument number. Removing an argument must drop
; its layout and renumber the layouts of the arguments behind it.

%Range = type { i64, ptr addrspace(1) }
%String = type { ptr addrspace(1), i32, i32 }

; CHECK: define internal i32 @dead_first(ptr %range, ptr %message) {{.*}}!cj.param.layouts ![[SHIFTED:[0-9]+]]
define internal i32 @dead_first(ptr %dead, ptr %range, ptr %message) gc "cangjie" !cj.param.layouts !0 {
  %a = load i32, ptr %range
  %field = getelementptr i8, ptr %message, i64 8
  %b = load i32, ptr %field
  %sum = add i32 %a, %b
  ret i32 %sum
}

; CHECK: define internal i32 @dead_with_layout(ptr %message) {{.*}}!cj.param.layouts ![[KEPT:[0-9]+]]
define internal i32 @dead_with_layout(ptr %range, ptr %message) gc "cangjie" !cj.param.layouts !1 {
  %a = load i32, ptr %message
  ret i32 %a
}

; CHECK: define internal i32 @only_layout_dead(ptr %p) gc "cangjie" {
define internal i32 @only_layout_dead(ptr %range, ptr %p) gc "cangjie" !cj.param.layouts !2 {
  %a = load i32, ptr %p
  ret i32 %a
}

define i32 @caller(ptr %range, ptr %message) gc "cangjie" {
  %a = call i32 @dead_first(ptr null, ptr %range, ptr %message)
  %b = call i32 @dead_with_layout(ptr %range, ptr %message)
  %c = call i32 @only_layout_dead(ptr %range, ptr %message)
  %ab = add i32 %a, %b
  %abc = add i32 %ab, %c
  ret i32 %abc
}

; CHECK-DAG: ![[SHIFTED]] = !{i32 0, %Range undef, i32 1, %String undef}
; CHECK-DAG: ![[KEPT]] = !{i32 0, %String undef}
!0 = !{i32 1, %Range undef, i32 2, %String undef}
!1 = !{i32 0, %Range undef, i32 1, %String undef}
!2 = !{i32 0, %Range undef}
