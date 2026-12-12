; REQUIRES: x86-registered-target
; RUN: opt -opaque-pointers -passes='simplifycfg<switch-to-lookup>' --cangjie-pipeline -S %s | FileCheck %s --check-prefix=CJ
; RUN: opt -opaque-pointers -passes='simplifycfg<switch-to-lookup>' -S %s | FileCheck %s --check-prefix=LOOKUP

target triple = "x86_64-unknown-linux-gnu"

; AS0 constants remain native even when the slots contain managed pointers.
@a = external global ptr addrspace(1)
@b = external global ptr addrspace(1)
@c = external global ptr addrspace(1)
@x = external addrspace(1) global i8
@y = external addrspace(1) global i8
@z = external addrspace(1) global i8

; LOOKUP-DAG: @switch.table.native = {{.*}}constant [3 x ptr]
; LOOKUP-DAG: @switch.table.managed = {{.*}}constant [3 x ptr addrspace(1)]
; CJ: @switch.table.native = {{.*}}constant [3 x ptr]
; CJ-NOT: @switch.table.managed
; CJ-LABEL: define ptr @native(
; CJ: getelementptr inbounds [3 x ptr], ptr @switch.table.native
; CJ: load ptr,
; CJ: phi ptr
define ptr @native(i32 %n) {
entry:
  switch i32 %n, label %done [ i32 0, label %one
                               i32 1, label %two
                               i32 2, label %three ]
one:
  br label %done
two:
  br label %done
three:
  br label %done
done:
  %p = phi ptr [ null, %entry ], [ @a, %one ], [ @b, %two ], [ @c, %three ]
  ret ptr %p
}

; CJ-LABEL: define ptr addrspace(1) @managed(
; CJ: switch i32
; CJ: phi ptr addrspace(1)
define ptr addrspace(1) @managed(i32 %n) {
entry:
  switch i32 %n, label %done [ i32 0, label %one
                               i32 1, label %two
                               i32 2, label %three ]
one:
  br label %done
two:
  br label %done
three:
  br label %done
done:
  %p = phi ptr addrspace(1) [ null, %entry ], [ @x, %one ], [ @y, %two ], [ @z, %three ]
  ret ptr addrspace(1) %p
}
