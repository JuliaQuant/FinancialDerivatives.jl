# Fixed environment for the QuantLib reference values in test/runtests.jl.
# Make each reference value with this image, so that the QuantLib version is always the same.
#
# Build, from the repository root:
#   docker build -t financialderivatives-quantlib:1.44 test/quantlib
# Run one script:
#   docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
#       financialderivatives-quantlib:1.44 /scripts/asian_reference.py
FROM python:3.12-slim

RUN pip install --no-cache-dir QuantLib==1.44

ENTRYPOINT ["python", "-I"]
