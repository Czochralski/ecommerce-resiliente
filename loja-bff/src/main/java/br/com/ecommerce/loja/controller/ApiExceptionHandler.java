package br.com.ecommerce.loja.controller;

import br.com.ecommerce.loja.common.ServicoIndisponivelException;
import io.github.resilience4j.circuitbreaker.CallNotPermittedException;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.HttpServerErrorException;
import org.springframework.web.client.ResourceAccessException;
import org.springframework.web.client.RestClientException;

import java.io.IOException;

/**
 * Transforma as exceções das chamadas aos serviços em respostas HTTP claras,
 * em vez do "500 Internal Server Error" genérico.
 */
@Slf4j
@RestControllerAdvice
public class ApiExceptionHandler {

    /** PASSO 1 - Timeout ou serviço inalcançável (conexão recusada). */
    @ExceptionHandler(ResourceAccessException.class)
    public ProblemDetail semResposta(ResourceAccessException e) {
        log.warn("Serviço não respondeu a tempo: {}", e.getMessage());
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.GATEWAY_TIMEOUT, e.getMessage());
        problem.setTitle("O serviço não respondeu a tempo");
        return problem;
    }

    /**
     * PASSO 2 - Circuito ABERTO: a chamada nem foi feita.
     * Resposta imediata (milissegundos), sem esperar o timeout do serviço doente.
     * PASSO 3: com o fallback, este handler só é usado se um método SEM fallback for bloqueado.
     */
    @ExceptionHandler(CallNotPermittedException.class)
    public ProblemDetail circuitoAberto(CallNotPermittedException e) {
        log.warn("Chamada bloqueada pelo Circuit Breaker: {}", e.getMessage());
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.SERVICE_UNAVAILABLE, e.getMessage());
        problem.setTitle("Circuito aberto: serviço temporariamente indisponível");
        return problem;
    }

    /** PASSO 2 - O serviço respondeu, mas com erro 5xx (ex.: Entrega intermitente). */
    @ExceptionHandler(HttpServerErrorException.class)
    public ProblemDetail erroNoServico(HttpServerErrorException e) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_GATEWAY, e.getResponseBodyAsString());
        problem.setTitle("O serviço de destino falhou");
        return problem;
    }

    /** PASSO 3 - Erro 4xx do serviço (ex.: produto inexistente), relançado pelo fallback: repassa o mesmo status. */
    @ExceptionHandler(HttpClientErrorException.class)
    public ProblemDetail erroDoCliente(HttpClientErrorException e) {
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(e.getStatusCode(), e.getResponseBodyAsString());
        problem.setTitle("Requisição recusada pelo serviço de destino");
        return problem;
    }

    /** PASSO 3 - O serviço está fora e o fallback também não tem como responder (produto fora do cache). */
    @ExceptionHandler(ServicoIndisponivelException.class)
    public ProblemDetail semContingencia(ServicoIndisponivelException e) {
        log.warn("Sem contingência possível: {}", e.getMessage());
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(HttpStatus.SERVICE_UNAVAILABLE, e.getMessage());
        problem.setTitle("Serviço indisponível");
        return problem;
    }

    /**
     * Rede de segurança: qualquer outra falha na chamada a um serviço.
     * Se a causa for de I/O (ex.: timeout lendo a resposta) -> 504; senão -> 502.
     * Os handlers acima são mais específicos e têm prioridade.
     */
    @ExceptionHandler(RestClientException.class)
    public ProblemDetail falhaNaChamada(RestClientException e) {
        boolean causaDeRede = false;
        for (Throwable c = e; c != null; c = c.getCause()) {
            if (c instanceof IOException) {
                causaDeRede = true;
                break;
            }
        }
        log.warn("Falha na chamada ao serviço: {}", e.getMessage());
        HttpStatus status = causaDeRede ? HttpStatus.GATEWAY_TIMEOUT : HttpStatus.BAD_GATEWAY;
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(status, e.getMessage());
        problem.setTitle(causaDeRede ? "O serviço não respondeu a tempo" : "Falha na chamada ao serviço");
        return problem;
    }
}
