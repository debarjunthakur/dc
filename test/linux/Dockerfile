# Clean Linux box for running dc's tests as an ordinary user: docker build -f test/linux/Dockerfile -t dc-test .
FROM golang:1.27
RUN apt-get update && apt-get install -y --no-install-recommends zsh python3 curl ca-certificates && rm -rf /var/lib/apt/lists/*
RUN useradd -m tester
USER tester
WORKDIR /home/tester/dc
COPY --chown=tester . .
CMD ["bash", "test/linux/inside.sh"]
