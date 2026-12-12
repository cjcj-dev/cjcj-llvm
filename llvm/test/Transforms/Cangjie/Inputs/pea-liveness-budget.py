import sys

with open(sys.argv[1]) as source:
    print(source.read())

slots = 1024
print('define ptr addrspace(1) @large() gc "cangjie" {')
print('  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)')
print('  %other = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @object.ti, i32 16)')
print(f'  %local = alloca [{slots} x ptr addrspace(1)]')
for i in range(slots):
    print(f'  br label %bb{i}')
    print(f'bb{i}:')
    print(f'  %slot{i} = getelementptr ptr addrspace(1), ptr %local, i64 {i}')
    print(f'  store ptr addrspace(1) %object, ptr %slot{i}')
print('  store ptr addrspace(1) %other, ptr %slot0')
print('  br label %exit')
print('exit:')
print('  %value = load ptr addrspace(1), ptr %slot0')
print('  ret ptr addrspace(1) %value')
print('}')
