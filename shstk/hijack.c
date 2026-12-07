/* The control: overwrite this function's own return address with the address of win(). With no
 * shadow stack the return lands in win(), which prints "hijacked" and exits 0. With a shadow
 * stack enforced the return does not match the shadow copy and the process dies (SIGSEGV).
 * Built with -O0 -fno-omit-frame-pointer so the return address sits just above the frame pointer. */
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static void win(void)
{
	static const char m[] = "hijacked\n";

	write(1, m, sizeof m - 1);
	_exit(0);
}

__attribute__((noinline)) static void victim(void)
{
	void **frame = __builtin_frame_address(0);

	frame[1] = (void *)win;
}

int main(void)
{
	char line[256];
	FILE *f = fopen("/proc/self/status", "r");

	if (f) {
		while (fgets(line, sizeof line, f))
			if (strncmp(line, "x86_Thread_features:", 20) == 0)
				fputs(line, stdout);
		fclose(f);
	}
	fflush(stdout);
	victim();
	puts("returned normally");
	return 1;
}
