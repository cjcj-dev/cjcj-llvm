; RUN: opt < %s -passes=argpromotion -S | FileCheck %s

; !cj.param.layouts is keyed by argument number. Promoting an argument must drop
; its layout and renumber the layouts of the arguments behind it.

%Pair = type { i32, i32 }
%String = type { ptr addrspace(1), i32, i32 }

; CHECK: define internal i32 @promoted(i32 %{{.*}}, i32 %{{.*}}, ptr %message) {{.*}}!cj.param.layouts ![[MD:[0-9]+]]
define internal i32 @promoted(ptr %pair, ptr %message) gc "cangjie" !cj.param.layouts !0 {
  %a = load i32, ptr %pair
  %second = getelementptr i8, ptr %pair, i64 4
  %b = load i32, ptr %second
  store i32 %a, ptr %message
  ret i32 %b
}

define i32 @caller(ptr %message) gc "cangjie" {
  %pair = alloca %Pair
  store i64 1, ptr %pair
  %r = call i32 @promoted(ptr %pair, ptr %message)
  ret i32 %r
}

; CHECK: ![[MD]] = !{i32 2, %String undef}
!0 = !{i32 0, %Pair undef, i32 1, %String undef}
