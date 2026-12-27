#include "vm.h"
int main(int c, char **v) { static vm_t vm; vm.mem = calloc((1u << 20) + 1, 8); FILE *f = fopen(v[1], "rb"); fread(vm.mem, 8, 1 << 20, f); fclose(f); f = fopen(v[2], "r"); fscanf(f, "%u %u %u %u %u %u %u %u %u %d", &vm.out, &vm.dir, &vm.up, &vm.down, &vm.drive, &vm.level, &vm.ticks, &vm.irqs, &vm.rng, &vm.run); return vm_run(&vm) != 1; }
