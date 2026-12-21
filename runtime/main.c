#include "runtime.h"

int main(int argc, char **argv) {
  alml_init(argc, argv);
  alml_release(alml_entry());
  return alml_shutdown();
}
