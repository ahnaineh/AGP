#!/bin/bash
cd packages/agp_agent

common="--provider chatgpt --model gpt-6.1-terra --judge-provider chatgpt --judge-model gpt-6.2-astra --system single-retrieval"
for i in 1 2 3; do
  dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split all $common --output ../../eval/results/2026-12-05-chatgpt-plan/larkspur-single-$i.json > ../../eval/results/2026-12-05-chatgpt-plan/larkspur-single-$i.log 2>&1 &
  sleep 15
done
( for i in 1 2 3; do dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/ami-es2008 --split all $common --output ../../eval/results/2026-12-05-chatgpt-plan/ami-single-$i.json > ../../eval/results/2026-12-05-chatgpt-plan/ami-single-$i.log 2>&1; done ) &
wait
for f in ../../eval/results/2026-12-05-chatgpt-plan/*-single-*.json; do echo "$f $(jq -c .summary $f)"; done
