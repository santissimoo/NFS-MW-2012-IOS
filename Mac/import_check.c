#include <stdio.h>
#include <string.h>

#include "GameCheck.h"

static void print_line(const char *line) { printf("  %s\n", line); }

int main(int argc, char **argv) {
  gamecheck_report report;
  if (argc != 3) {
    fprintf(stderr, "Usage: %s image FILE | folder DIRECTORY\n", argv[0]);
    return 2;
  }
  if (strcmp(argv[1], "image") == 0) {
    gamecheck_probe_image(argv[2], print_line, &report);
    return report.state == GC_DISC_IMAGE_NOT_YET ? 0 : 1;
  }
  if (strcmp(argv[1], "folder") != 0) return 2;
  gamecheck_verify_folder(argv[2], NULL, 0, NULL, &report);
  if (report.state == GC_NOT_GAME_FOLDER || report.state == GC_UNREADABLE_EXECUTABLE) {
    printf("%s\n", report.message);
    return 1;
  }
  printf("default.xex: title ID %08X, media ID %08X, version %08X\n", report.title_id,
         report.media_id, report.version);
  return 0;
}
