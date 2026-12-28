#include <netdb.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
int main(int c, char **v) { for (int i = 0; i < 8; i++) { struct addrinfo h = {.ai_socktype = SOCK_STREAM}, *l; if (!getaddrinfo("example.com", "80", &h, &l)) { int s = socket(l->ai_family, SOCK_STREAM, 0); if (!connect(s, l->ai_addr, l->ai_addrlen)) { const char *q = "GET / HTTP/1.0\r\nHost: example.com\r\n\r\n"; write(s, q, strlen(q)); char b[4096]; long n = read(s, b, 4096); if (n > 0) { FILE *f = fopen(v[1], "a"); fprintf(f, "%ld\n", n); fclose(f); } } close(s); freeaddrinfo(l); } usleep(400000); } sleep(30); }
