// Runs the game's library as a program, for what the launcher asks it before starting its activity
// (`--check-system`). It loads the libdwe-game.so beside it and calls the game's own main, so the
// answer is the engine's and not a copy of its rules.
#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define GAME_LIBRARY "libdwe-game.so"
#define EXIT_NO_GAME 127

typedef int (*GameMain)(int, char**);

int main(int argc, char** argv) {
  char path[PATH_MAX];
  const ssize_t length = readlink("/proc/self/exe", path, sizeof path - sizeof GAME_LIBRARY);
  if (length <= 0) {
    fprintf(stderr, "dwe-probe: cannot find its own folder\n");
    return EXIT_NO_GAME;
  }
  path[length] = '\0';
  char* slash = strrchr(path, '/');
  if (slash == NULL) {
    fprintf(stderr, "dwe-probe: cannot find its own folder\n");
    return EXIT_NO_GAME;
  }
  memcpy(slash + 1, GAME_LIBRARY, sizeof GAME_LIBRARY);
  void* game = dlopen(path, RTLD_NOW);
  if (game == NULL) {
    fprintf(stderr, "dwe-probe: %s\n", dlerror());
    return EXIT_NO_GAME;
  }
  GameMain game_main = (GameMain)dlsym(game, "main");
  if (game_main == NULL) {
    fprintf(stderr, "dwe-probe: %s\n", dlerror());
    return EXIT_NO_GAME;
  }
  const int code = game_main(argc, argv);
  fflush(NULL);
  // Not exit(): the library's destructors would unload drivers that still have threads.
  _exit(code);
}
