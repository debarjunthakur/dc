# Clean Linux box for running hpt's tests as an ordinary user: docker build -f test/linux/Dockerfile -t hpt-test .
FROM golang:1.27
RUN apt-get update && apt-get install -y --no-install-recommends zsh fish tmux python3 curl ca-certificates && rm -rf /var/lib/apt/lists/*
RUN useradd -m tester
USER tester
WORKDIR /home/tester/hpt
COPY --chown=tester . .
CMD ["bash", "test/linux/inside.sh"]
